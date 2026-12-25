import Testing

@Test func identicalWordListsHaveNoDifference() {
    #expect(previewDifferenceCount(["a", "b", "c"], ["a", "b", "c"]) == 0)
    #expect(previewDifferences(["a", "b"], ["a", "b"]).isEmpty)
}

@Test func oneWordMissingInTheMiddleCounts() {
    #expect(previewDifferenceCount(["a", "b", "c"], ["a", "c"]) == 1)
    #expect(previewDifferences(["a", "b", "c"], ["a", "c"]) == [PreviewDifference(preview: "b", final: nil)])
}

@Test func oneWrongWordCounts() {
    #expect(previewDifferenceCount(["a", "b", "c"], ["a", "x", "c"]) == 1)
    #expect(previewDifferences(["a", "b", "c"], ["a", "x", "c"]) == [PreviewDifference(preview: "b", final: "x")])
}

@Test func finalWordsAfterTheComparedPartAreFree() {
    #expect(previewDifferenceCount(["a", "b"], ["a", "b", "c", "d"]) == 0)
    #expect(previewDifferenceCount([], ["a", "b"]) == 0)
}

@Test func aFinalWordMissingAtTheEndStillCounts() {
    #expect(previewDifferenceCount(["a", "b", "c"], ["a", "b"]) == 1)
    #expect(previewDifferences(["a", "b", "c"], ["a", "b"]) == [PreviewDifference(preview: "c", final: nil)])
}

@Test func emptyFinalTextCountsEveryComparedWord() {
    #expect(previewDifferenceCount(["a", "b"], []) == 2)
    #expect(previewDifferenceCount([], []) == 0)
}

@Test func aMiddleGapIsNotHiddenByTheFreeEnd() {
    #expect(previewDifferenceCount(["a", "b", "c"], ["a", "c", "d"]) == 1)
    #expect(previewDifferenceCount(["a", "b", "c"], ["a", "x", "y", "c"]) == 2)
}
