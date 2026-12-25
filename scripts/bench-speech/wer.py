import json,re,unicodedata,random,statistics as st,sys

ONES_EN="zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen".split()
TENS_EN="zero zero twenty thirty forty fifty sixty seventy eighty ninety".split()
def en_below_1000(n):
    if n<20: return ONES_EN[n]
    if n<100:
        return TENS_EN[n//10] + ('' if n%10==0 else ' '+ONES_EN[n%10])
    r=ONES_EN[n//100]+' hundred'
    if n%100: r+=' '+en_below_1000(n%100)
    return r
def en_int(n):
    if n<0: return 'minus '+en_int(-n)
    if n<1000: return en_below_1000(n)
    if n<1_000_000:
        r=en_int(n//1000)+' thousand'
        if n%1000: r+=' '+en_int(n%1000)
        return r
    if n<1_000_000_000:
        r=en_int(n//1_000_000)+' million'
        if n%1_000_000: r+=' '+en_int(n%1_000_000)
        return r
    return ' '.join(ONES_EN[int(c)] for c in str(n))
def en_number(raw):
    raw=raw.replace(',','')
    if '.' in raw:
        a,b=raw.split('.',1)
        return en_int(int(a))+' point '+' '.join(ONES_EN[int(c)] for c in b)
    n=int(raw)
    s=str(n)
    if len(s)==4 and 1100<=n<=2099:
        if n%100==0: return en_int(n//100)+' hundred' if n<2000 else 'two thousand'
        hi,lo=divmod(n,100)
        if lo<10:
            return en_int(hi)+' oh '+ONES_EN[lo]
        if lo<20:
            return en_int(hi)+' '+ONES_EN[lo]
        return en_int(hi)+' '+en_below_1000(lo)
    return en_int(n)
REPLACERS_EN=[
 (r"\bwon't\b","will not"),(r"\bcan't\b","can not"),(r"\blet's\b","let us"),
 (r"\bain't\b","aint"),(r"\by'all\b","you all"),(r"\bwanna\b","want to"),
 (r"\bgotta\b","got to"),(r"\bgonna\b","going to"),(r"\bimma\b","i am going to"),
 (r"\bwoulda\b","would have"),(r"\bcoulda\b","could have"),(r"\bshoulda\b","should have"),
 (r"\bma'am\b","madam"),(r"\bmrs\b","missus "),(r"\bmr\b","mister "),
 (r"\bdr\b","doctor "),(r"\bst\b","saint "),(r"\bprof\b","professor "),(r"\bcapt\b","captain "),
 (r"\bgov\b","governor "),(r"\bgen\b","general "),(r"\bsen\b","senator "),
 (r"\brep\b","representative "),(r"\bpres\b","president "),
 (r"'d been\b"," had been"),(r"'s been\b"," has been"),(r"'d gone\b"," had gone"),(r"'s gone\b"," has gone"),
 (r"'d done\b"," had done"),(r"'s got\b"," has got"),
 (r"n't\b"," not"),(r"'re\b"," are"),(r"'s\b"," is"),(r"'d\b"," would"),(r"'ll\b"," will"),(r"'t\b"," not"),(r"'ve\b"," have"),(r"'m\b"," am"),
]

EN_ORDINAL_IRREG={"one":"first","two":"second","three":"third","five":"fifth","eight":"eighth","nine":"ninth","twelve":"twelfth"}
def en_ordinal_word(w):
    if w in EN_ORDINAL_IRREG: return EN_ORDINAL_IRREG[w]
    if w.endswith("y"): return w[:-1]+"ieth"
    return w+"th"
def en_ordinal(n):
    words=en_int(n).split()
    words[-1]=en_ordinal_word(words[-1])
    return ' '.join(words)
def en_pluralize_last(words):
    if not words: return words
    w=words[-1]
    if w.endswith("y"): words[-1]=w[:-1]+"ies"
    elif w.endswith("s"): pass
    else: words[-1]=w+"s"
    return words
EN_SPELLING={
 "harbour":"harbor","behaviour":"behavior","colour":"color","favourite":"favorite","neighbour":"neighbor",
 "centre":"center","theatre":"theater","metre":"meter","litre":"liter","fibre":"fiber","calibre":"caliber",
 "organise":"organize","organised":"organized","realise":"realize","realised":"realized",
 "recognise":"recognize","recognised":"recognized","specialise":"specialize","specialised":"specialized",
 "analyse":"analyze","analysed":"analyzed","defence":"defense","offence":"offense","licence":"license",
 "programme":"program","catalogue":"catalog","travelling":"traveling","travelled":"traveled",
 "cancelled":"canceled","traveller":"traveler","jewellery":"jewelry","grey":"gray","aeroplane":"airplane",
 "practise":"practice","cheque":"check","tyre":"tire","storey":"story","plough":"plow",
 "modelling":"modeling","modelled":"modeled","labelling":"labeling","labelled":"labeled",
 "fuelled":"fueled","fuelling":"fueling","signalling":"signaling","signalled":"signaled",
}
def en_spell(s):
    return ' '.join(EN_SPELLING.get(w,w) for w in s.split())

def norm_en(s):
    s=s.lower()
    s=re.sub(r"[<\[][^>\]]*[>\]]","",s)
    s=re.sub(r"\(([^)]+?)\)","",s)
    s=re.sub(r"\b(hmm|mm|mhm|mmm|uh|um)\b","",s)
    s=re.sub(r"\s+'","'",s)
    for pat,rep in REPLACERS_EN: s=re.sub(pat,rep,s)
    s=re.sub(r"(\d),(\d)",r"\1\2",s)
    s=re.sub(r"\.([^0-9]|$)",r" \1",s)
    out=[]
    for ch in s:
        if ch in '.%$': out.append(ch); continue
        if unicodedata.category(ch)[0] in 'PS': out.append(' '); continue
        if unicodedata.category(ch)=='Mn': continue
        out.append(ch)
    s=''.join(out)
    s=re.sub(r"(\d+)(st|nd|rd|th)\b",lambda m: ' '+en_ordinal(int(m.group(1)))+' ',s)
    s=re.sub(r"(\d{4})s\b",lambda m: ' '+' '.join(en_pluralize_last(en_number(m.group(1)).split()))+' ',s)
    s=re.sub(r"(\d+(?:\.\d+)?)\s*%",lambda m: ' '+en_number(m.group(1))+' percent ',s)
    s=re.sub(r"\$\s*(\d+(?:\.\d+)?)",lambda m: ' '+en_number(m.group(1))+' dollars ',s)
    s=re.sub(r"(\d+(?:\.\d+)?)",lambda m: ' '+en_number(m.group(1))+' ',s)
    s=en_spell(s)
    s=re.sub(r"[.$]"," ",s)
    s=re.sub(r"\s+"," ",s).strip()
    return s

ES_ONES="cero uno dos tres cuatro cinco seis siete ocho nueve diez once doce trece catorce quince dieciséis diecisiete dieciocho diecinueve".split()
ES_TWENTIES=["veinte","veintiuno","veintidós","veintitrés","veinticuatro","veinticinco","veintiséis","veintisiete","veintiocho","veintinueve"]
ES_TENS={30:"treinta",40:"cuarenta",50:"cincuenta",60:"sesenta",70:"setenta",80:"ochenta",90:"noventa"}
ES_HUNDREDS={1:"ciento",2:"doscientos",3:"trescientos",4:"cuatrocientos",5:"quinientos",6:"seiscientos",7:"setecientos",8:"ochocientos",9:"novecientos"}
def es_below_100(n):
    if n<20: return ES_ONES[n]
    if n<30: return ES_TWENTIES[n-20]
    tens=n//10*10; unit=n%10
    r=ES_TENS[tens]
    if unit: r+=' y '+ES_ONES[unit]
    return r
def es_below_1000(n):
    if n<100: return es_below_100(n)
    if n==100: return 'cien'
    h=n//100; r=ES_HUNDREDS[h]; rem=n%100
    if rem: r+=' '+es_below_100(rem)
    return r
def es_int(n):
    if n<1000: return es_below_1000(n)
    if n<1_000_000:
        th=n//1000
        r=('mil' if th==1 else es_below_1000(th)+' mil')
        if n%1000: r+=' '+es_below_1000(n%1000)
        return r
    r=es_int(n//1_000_000)+' millones'
    if n%1_000_000: r+=' '+es_int(n%1_000_000)
    return r
DE_ONES="null eins zwei drei vier fünf sechs sieben acht neun zehn elf zwölf dreizehn vierzehn fünfzehn sechzehn siebzehn achtzehn neunzehn".split()
DE_TENS={20:"zwanzig",30:"dreißig",40:"vierzig",50:"fünfzig",60:"sechzig",70:"siebzig",80:"achtzig",90:"neunzig"}
def de_below_100(n):
    if n<20: return DE_ONES[n]
    tens=n//10*10; unit=n%10
    if unit==0: return DE_TENS[tens]
    base=DE_TENS[tens]
    u='ein' if unit==1 else DE_ONES[unit]
    return u+'und'+base
def de_below_1000(n):
    if n<100: return de_below_100(n)
    h=n//100; rem=n%100
    prefix='ein' if h==1 else DE_ONES[h]
    r=prefix+'hundert'
    if rem: r+=de_below_100(rem)
    return r
def de_int(n):
    if n<1000: return de_below_1000(n)
    if n<1_000_000:
        th=n//1000
        r=('ein' if th==1 else de_below_1000(th))+'tausend'
        if n%1000: r+=de_below_1000(n%1000)
        return r
    return de_int(n//1_000_000)+' millionen'+(' '+de_int(n%1_000_000) if n%1_000_000 else '')
def norm_es_de(s,l):
    s=unicodedata.normalize('NFC',s.lower())
    s=re.sub(r'(?<=\d)[.,\s](?=\d{3}\b)','',s)
    conv=es_int if l=='es' else de_int
    s=re.sub(r'\d+',lambda m:' '+conv(int(m.group(0)))+' ',s)
    return ' '.join(re.sub(r'[^\w\s]',' ',s).split())

def edit(a,b):
    prev=list(range(len(b)+1))
    for i,x in enumerate(a,1):
        cur=[i]
        for j,y in enumerate(b,1):
            cur.append(min(prev[j]+1,cur[j-1]+1,prev[j-1]+(x!=y)))
        prev=cur
    return prev[-1]

def score_items(items):
    groups = {"en": [], "es": [], "de": []}
    for item in items:
        lang = item["lang"]
        groups.setdefault(lang, []).append(item)
    result = {}
    for lang, rows in groups.items():
        if not rows:
            continue
        errors = 0
        words = 0
        for item in rows:
            ref = (norm_en(item["ref"]) if lang == "en" else norm_es_de(item["ref"], lang)).split()
            hyp = (norm_en(item["hyp"]) if lang == "en" else norm_es_de(item["hyp"], lang)).split()
            errors += edit(ref, hyp)
            words += len(ref)
        result[lang] = {"wer": 100.0 * errors / max(1, words), "errors": errors, "words": words, "n": len(rows)}
    return result


def main():
    if len(sys.argv) < 2:
        sys.exit("usage: wer.py results.json [...]")
    merged = {}
    for path in sys.argv[1:]:
        data = json.load(open(path))
        for item in data["items"]:
            merged[(item["lang"], item["wav"])] = item
    report = score_items(list(merged.values()))
    json.dump(report, sys.stdout, indent=1, sort_keys=True)
    print()


if __name__ == "__main__":
    main()
