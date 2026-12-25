#!/usr/bin/env python3
"""Run long commands detached from an agent, wait for them without polling, and wake an agent when they end.

  jobs.py run <label> [--wake '<command>'] -- <command>   start and return at once
  jobs.py wait <label...> [--timeout seconds]             block until all have ended
  jobs.py status [label...]
  jobs.py log <label> [lines]
  jobs.py stop <label>

Exit code of wait: 0 all succeeded, 1 one failed or died, 124 timed out.
The wake command gets JOB_LABEL, JOB_RC, JOB_LOG and JOB_MESSAGE in its environment.
Jobs live in $JOBS_DIR, or in .agent-jobs/ at the top of the git worktree. Needs macOS, Linux or WSL.
"""
import json, os, shlex, signal, subprocess, sys, time

TOP = subprocess.run(["git", "rev-parse", "--show-toplevel"], capture_output=True, text=True).stdout.strip() or os.getcwd()
JOBS = os.path.abspath(os.environ.get("JOBS_DIR") or os.path.join(TOP, ".agent-jobs"))


def path(label, ext):
    if not label.replace("-", "").replace("_", "").isalnum():
        sys.exit("label: letters, digits, - and _ only")
    return os.path.join(JOBS, label + ext)


def save(info):
    tmp = path(info["label"], ".tmp")
    with open(tmp, "w") as f:
        json.dump(info, f, indent=1)
    os.replace(tmp, path(info["label"], ".json"))


def load(label):
    try:
        with open(path(label, ".json")) as f:
            info = json.load(f)
    except OSError:
        sys.exit(f"no job '{label}'")
    if info["state"] == "running" and not alive(info["pid"]):
        with open(path(label, ".json")) as f:
            info = json.load(f)
        if info["state"] == "running":
            info["state"] = "died"
    return info


def alive(pid):
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True


def tail(label, n):
    try:
        with open(path(label, ".log"), errors="replace") as f:
            return "".join(f.readlines()[-n:])
    except OSError:
        return ""


def line(i):
    end = f" rc={i['rc']} {i['seconds']} s" if i["state"] == "finished" else ""
    return f"{i['label']}: {i['state']}{end}  {i['command'][:120]}"


def supervise(label, command, wake):
    start = time.time()
    info = dict(label=label, command=command, state="running", pid=os.getpid(), started=start)
    save(info)
    with open(path(label, ".log"), "w") as out:
        rc = subprocess.run(command, shell=True, stdin=subprocess.DEVNULL, stdout=out, stderr=subprocess.STDOUT).returncode
    info.update(state="finished", rc=rc, seconds=round(time.time() - start, 1))
    save(info)
    if wake:
        message = (f"Background job '{label}' finished: exit code {rc}, {info['seconds']} s. "
                   f"Log: {path(label, '.log')}\nLast lines:\n{tail(label, 25)}\nContinue your task from here.")
        env = dict(os.environ, JOB_LABEL=label, JOB_RC=str(rc), JOB_LOG=path(label, ".log"), JOB_MESSAGE=message)
        with open(path(label, ".wake.log"), "w") as out:
            subprocess.run(wake, shell=True, env=env, stdin=subprocess.DEVNULL, stdout=out, stderr=subprocess.STDOUT)


def run(a):
    label, wake, rest = a[0], "", a[1:]
    if rest[:1] == ["--wake"] and len(rest) > 1:
        wake, rest = rest[1], rest[2:]
    if rest[:1] != ["--"] or len(rest) < 2:
        sys.exit(__doc__)
    command = rest[1] if len(rest) == 2 else shlex.join(rest[1:])
    if os.path.exists(path(label, ".json")) and load(label)["state"] == "running":
        sys.exit(f"job '{label}' is already running")
    os.makedirs(JOBS, exist_ok=True)
    with open(os.path.join(JOBS, ".gitignore"), "w") as f:
        f.write("*\n")
    for ext in (".json", ".log", ".wake.log"):
        if os.path.exists(path(label, ext)):
            os.remove(path(label, ext))
    subprocess.Popen([sys.executable, os.path.abspath(__file__), "_supervise", label, command, wake],
                     env=dict(os.environ, JOBS_DIR=JOBS), start_new_session=True,
                     stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    for _ in range(100):
        if os.path.exists(path(label, ".json")):
            break
        time.sleep(0.05)
    else:
        sys.exit(f"job '{label}' did not start")
    print(f"started '{label}'; log {path(label, '.log')}")


def wait(a):
    limit = None
    if "--timeout" in a:
        k = a.index("--timeout")
        limit = time.time() + float(a[k + 1])
        a = a[:k] + a[k + 2:]
    if not a:
        sys.exit(__doc__)
    while any(load(x)["state"] == "running" for x in a):
        if limit and time.time() > limit:
            print("\n".join(line(load(x)) for x in a))
            sys.exit(124)
        time.sleep(2)
    bad = False
    for x in a:
        i = load(x)
        print(line(i))
        if i.get("rc") != 0:
            bad = True
            print(tail(x, 25), end="")
    sys.exit(1 if bad else 0)


def main(a):
    if a[:1] == ["run"] and len(a) > 3:
        run(a[1:])
    elif a[:1] == ["_supervise"] and len(a) == 4:
        supervise(*a[1:])
    elif a[:1] == ["wait"]:
        wait(a[1:])
    elif a[:1] == ["status"]:
        names = a[1:] or sorted(f[:-5] for f in (os.listdir(JOBS) if os.path.isdir(JOBS) else []) if f.endswith(".json"))
        print("\n".join(line(load(x)) for x in names) or "no jobs")
    elif a[:1] == ["log"] and len(a) in (2, 3):
        print(tail(a[1], int(a[2]) if len(a) == 3 else 25), end="")
    elif a[:1] == ["stop"] and len(a) == 2:
        i = load(a[1])
        if i["state"] == "running":
            os.killpg(i["pid"], signal.SIGTERM)
        print(f"stopped '{a[1]}'")
    else:
        sys.exit(__doc__)


main(sys.argv[1:])
