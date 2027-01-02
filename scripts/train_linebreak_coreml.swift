#!/usr/bin/env swift
// Reproducible CreateML trainer for Picktype's lightweight line-break reflow classifier.
// Generates LineBreakReflowClassifier.mlmodelc (< 500 KB, runs on both arm64 Full & x86_64 Lite).

import CoreML
import CreateML
import Foundation
import TabularData

struct LineBreakSample {
    let prevLen: Double
    let curLen: Double
    let prevLenRatio: Double
    let curLenRatio: Double
    let prevEndsSentence: Double
    let prevEndsCloseQuote: Double
    let prevEndsHyphen: Double
    let prevEndsColon: Double
    let prevEndsComma: Double
    let curStartsLower: Double
    let curStartsUpper: Double
    let curStartsOpenQuote: Double
    let curStartsList: Double
    let isCJKPair: Double
    let label: String // "MERGE" or "BREAK"
}

// Deterministic LCG so training is 100% reproducible across machines
struct SeededRNG {
    var state: UInt64 = 0x5049_434B_5459_5045 // "PICKTYPE"
    mutating func nextDouble() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double((state >> 11) & 0x1FFFFF) / Double(0x200000)
    }
    mutating func range(_ lo: Double, _ hi: Double) -> Double {
        lo + (hi - lo) * nextDouble()
    }
    mutating func chance(_ p: Double) -> Bool {
        nextDouble() < p
    }
}

var rng = SeededRNG()
var samples: [LineBreakSample] = []
samples.reserveCapacity(5200)

// 1. Non-sentence-ending wrap (English & Chinese) -> MERGE (1200)
for _ in 0..<1200 {
    let isCJK = rng.chance(0.32)
    let med = isCJK ? rng.range(26, 40) : rng.range(58, 78)
    let pRatio = rng.range(0.80, 1.18)
    let cRatio = rng.range(0.35, 1.15)
    let hasComma = rng.chance(0.28)
    let lower = isCJK ? 0.0 : (rng.chance(0.82) ? 1.0 : 0.0)
    let upper = isCJK ? 0.0 : (1.0 - lower)
    samples.append(LineBreakSample(
        prevLen: (med * pRatio).rounded(),
        curLen: (med * cRatio).rounded(),
        prevLenRatio: pRatio,
        curLenRatio: cRatio,
        prevEndsSentence: 0,
        prevEndsCloseQuote: 0,
        prevEndsHyphen: 0,
        prevEndsColon: 0,
        prevEndsComma: hasComma ? 1 : 0,
        curStartsLower: lower,
        curStartsUpper: upper,
        curStartsOpenQuote: rng.chance(0.06) ? 1 : 0,
        curStartsList: 0,
        isCJKPair: isCJK ? 1 : 0,
        label: "MERGE"
    ))
}

// 2. Hyphenated word wrap -> MERGE (500)
for _ in 0..<500 {
    let med = rng.range(55, 78)
    let pRatio = rng.range(0.82, 1.18)
    let cRatio = rng.range(0.30, 1.15)
    samples.append(LineBreakSample(
        prevLen: (med * pRatio).rounded(),
        curLen: (med * cRatio).rounded(),
        prevLenRatio: pRatio,
        curLenRatio: cRatio,
        prevEndsSentence: 0,
        prevEndsCloseQuote: 0,
        prevEndsHyphen: 1,
        prevEndsColon: 0,
        prevEndsComma: 0,
        curStartsLower: 1,
        curStartsUpper: 0,
        curStartsOpenQuote: 0,
        curStartsList: 0,
        isCJKPair: 0,
        label: "MERGE"
    ))
}

// 3. Full-width line ending in sentence punctuation followed by mid-paragraph continuation -> MERGE (900)
for _ in 0..<900 {
    let isCJK = rng.chance(0.30)
    let med = isCJK ? rng.range(28, 42) : rng.range(58, 78)
    let pRatio = rng.range(0.92, 1.20)
    let cRatio = rng.range(0.45, 1.16)
    let closeQ = rng.chance(0.14)
    samples.append(LineBreakSample(
        prevLen: (med * pRatio).rounded(),
        curLen: (med * cRatio).rounded(),
        prevLenRatio: pRatio,
        curLenRatio: cRatio,
        prevEndsSentence: 1,
        prevEndsCloseQuote: closeQ ? 1 : 0,
        prevEndsHyphen: 0,
        prevEndsColon: 0,
        prevEndsComma: 0,
        curStartsLower: 0,
        curStartsUpper: isCJK ? 0 : 1,
        curStartsOpenQuote: rng.chance(0.08) ? 1 : 0,
        curStartsList: 0,
        isCJKPair: isCJK ? 1 : 0,
        label: "MERGE"
    ))
}

// 4. Short tail line ending in sentence punctuation (paragraph end) -> BREAK (1100)
for _ in 0..<1100 {
    let isCJK = rng.chance(0.32)
    let med = isCJK ? rng.range(26, 42) : rng.range(56, 78)
    let pRatio = rng.range(0.10, 0.78)
    let cRatio = rng.range(0.35, 1.15)
    let closeQ = rng.chance(0.22)
    samples.append(LineBreakSample(
        prevLen: (med * pRatio).rounded(),
        curLen: (med * cRatio).rounded(),
        prevLenRatio: pRatio,
        curLenRatio: cRatio,
        prevEndsSentence: 1,
        prevEndsCloseQuote: closeQ ? 1 : 0,
        prevEndsHyphen: 0,
        prevEndsColon: 0,
        prevEndsComma: 0,
        curStartsLower: 0,
        curStartsUpper: isCJK ? 0 : 1,
        curStartsOpenQuote: rng.chance(0.20) ? 1 : 0,
        curStartsList: 0,
        isCJKPair: isCJK ? 1 : 0,
        label: "BREAK"
    ))
}

// 5. Dialogue boundary: ends with close quote + sentence, next opens quote -> BREAK (450)
for _ in 0..<450 {
    let isCJK = rng.chance(0.35)
    let med = isCJK ? rng.range(26, 40) : rng.range(58, 76)
    let pRatio = rng.range(0.35, 1.05)
    let cRatio = rng.range(0.25, 1.10)
    samples.append(LineBreakSample(
        prevLen: (med * pRatio).rounded(),
        curLen: (med * cRatio).rounded(),
        prevLenRatio: pRatio,
        curLenRatio: cRatio,
        prevEndsSentence: 1,
        prevEndsCloseQuote: 1,
        prevEndsHyphen: 0,
        prevEndsColon: 0,
        prevEndsComma: 0,
        curStartsLower: 0,
        curStartsUpper: 0,
        curStartsOpenQuote: 1,
        curStartsList: 0,
        isCJKPair: isCJK ? 1 : 0,
        label: "BREAK"
    ))
}

// 6. List item start -> BREAK (500)
for _ in 0..<500 {
    let isCJK = rng.chance(0.35)
    let med = isCJK ? rng.range(26, 40) : rng.range(55, 75)
    let pRatio = rng.range(0.20, 1.10)
    let cRatio = rng.range(0.20, 1.05)
    samples.append(LineBreakSample(
        prevLen: (med * pRatio).rounded(),
        curLen: (med * cRatio).rounded(),
        prevLenRatio: pRatio,
        curLenRatio: cRatio,
        prevEndsSentence: rng.chance(0.55) ? 1 : 0,
        prevEndsCloseQuote: 0,
        prevEndsHyphen: 0,
        prevEndsColon: rng.chance(0.30) ? 1 : 0,
        prevEndsComma: rng.chance(0.10) ? 1 : 0,
        curStartsLower: 0,
        curStartsUpper: 0,
        curStartsOpenQuote: 0,
        curStartsList: 1,
        isCJKPair: isCJK ? 1 : 0,
        label: "BREAK"
    ))
}

// 7. Short heading / colon intro line -> BREAK (350)
for _ in 0..<350 {
    let isCJK = rng.chance(0.35)
    let med = isCJK ? rng.range(26, 40) : rng.range(55, 76)
    let pRatio = rng.range(0.08, 0.56)
    let cRatio = rng.range(0.45, 1.15)
    let isColon = rng.chance(0.45)
    samples.append(LineBreakSample(
        prevLen: (med * pRatio).rounded(),
        curLen: (med * cRatio).rounded(),
        prevLenRatio: pRatio,
        curLenRatio: cRatio,
        prevEndsSentence: 0,
        prevEndsCloseQuote: 0,
        prevEndsHyphen: 0,
        prevEndsColon: isColon ? 1 : 0,
        prevEndsComma: 0,
        curStartsLower: 0,
        curStartsUpper: isCJK ? 0 : 1,
        curStartsOpenQuote: rng.chance(0.15) ? 1 : 0,
        curStartsList: rng.chance(0.25) ? 1 : 0,
        isCJKPair: isCJK ? 1 : 0,
        label: "BREAK"
    ))
}

// 8. Mid-sentence hard wrap around ~82-92% width (justify / long word wrapped to next line) -> MERGE (300)
for _ in 0..<300 {
    let isCJK = rng.chance(0.20)
    let med = isCJK ? rng.range(28, 40) : rng.range(58, 76)
    let pRatio = rng.range(0.70, 0.90)
    let cRatio = rng.range(0.40, 1.10)
    samples.append(LineBreakSample(
        prevLen: (med * pRatio).rounded(),
        curLen: (med * cRatio).rounded(),
        prevLenRatio: pRatio,
        curLenRatio: cRatio,
        prevEndsSentence: 0,
        prevEndsCloseQuote: 0,
        prevEndsHyphen: 0,
        prevEndsColon: 0,
        prevEndsComma: rng.chance(0.25) ? 1 : 0,
        curStartsLower: isCJK ? 0 : 1,
        curStartsUpper: 0,
        curStartsOpenQuote: 0,
        curStartsList: 0,
        isCJKPair: isCJK ? 1 : 0,
        label: "MERGE"
    ))
}

// 9. Realistic borderline ambiguous samples (0.76-0.93 ratio sentence ends) for smooth probability calibration (300)
for _ in 0..<300 {
    let isCJK = rng.chance(0.30)
    let med = isCJK ? rng.range(26, 40) : rng.range(58, 78)
    let pRatio = rng.range(0.76, 0.93)
    let cRatio = rng.range(0.40, 1.12)
    let isBreak = pRatio < 0.84 ? rng.chance(0.72) : rng.chance(0.28)
    samples.append(LineBreakSample(
        prevLen: (med * pRatio).rounded(),
        curLen: (med * cRatio).rounded(),
        prevLenRatio: pRatio,
        curLenRatio: cRatio,
        prevEndsSentence: 1,
        prevEndsCloseQuote: rng.chance(0.18) ? 1 : 0,
        prevEndsHyphen: 0,
        prevEndsColon: 0,
        prevEndsComma: 0,
        curStartsLower: 0,
        curStartsUpper: isCJK ? 0 : 1,
        curStartsOpenQuote: (isBreak && rng.chance(0.15)) ? 1 : 0,
        curStartsList: 0,
        isCJKPair: isCJK ? 1 : 0,
        label: isBreak ? "BREAK" : "MERGE"
    ))
}

// Deterministic Fisher-Yates shuffle
for i in stride(from: samples.count - 1, through: 1, by: -1) {
    let j = Int(rng.nextDouble() * Double(i + 1)) % (i + 1)
    samples.swapAt(i, j)
}

var df = DataFrame()
df.append(column: Column(name: "prevLen", contents: samples.map(\.prevLen)))
df.append(column: Column(name: "curLen", contents: samples.map(\.curLen)))
df.append(column: Column(name: "prevLenRatio", contents: samples.map(\.prevLenRatio)))
df.append(column: Column(name: "curLenRatio", contents: samples.map(\.curLenRatio)))
df.append(column: Column(name: "prevEndsSentence", contents: samples.map(\.prevEndsSentence)))
df.append(column: Column(name: "prevEndsCloseQuote", contents: samples.map(\.prevEndsCloseQuote)))
df.append(column: Column(name: "prevEndsHyphen", contents: samples.map(\.prevEndsHyphen)))
df.append(column: Column(name: "prevEndsColon", contents: samples.map(\.prevEndsColon)))
df.append(column: Column(name: "prevEndsComma", contents: samples.map(\.prevEndsComma)))
df.append(column: Column(name: "curStartsLower", contents: samples.map(\.curStartsLower)))
df.append(column: Column(name: "curStartsUpper", contents: samples.map(\.curStartsUpper)))
df.append(column: Column(name: "curStartsOpenQuote", contents: samples.map(\.curStartsOpenQuote)))
df.append(column: Column(name: "curStartsList", contents: samples.map(\.curStartsList)))
df.append(column: Column(name: "isCJKPair", contents: samples.map(\.isCJKPair)))
df.append(column: Column(name: "label", contents: samples.map(\.label)))

let splitIdx = Int(Double(samples.count) * 0.8)
let trainDF = DataFrame(df[0..<splitIdx])
let valDF = DataFrame(df[splitIdx..<samples.count])

let params = MLBoostedTreeClassifier.ModelParameters(
    maxDepth: 5,
    maxIterations: 40
)
let classifier = try MLBoostedTreeClassifier(trainingData: trainDF, targetColumn: "label", parameters: params)
let eval = classifier.evaluation(on: valDF)
let trainAcc = (1.0 - classifier.trainingMetrics.classificationError) * 100.0
let valAcc = (1.0 - eval.classificationError) * 100.0
print(String(format: "Samples: %d (train=%d, val=%d)", samples.count, splitIdx, samples.count - splitIdx))
print(String(format: "Train accuracy: %.2f%% | Val accuracy: %.2f%%", trainAcc, valAcc))

let fm = FileManager.default
let tmpModelURL = URL(fileURLWithPath: "/tmp/LineBreakReflowClassifier.mlmodel")
try? fm.removeItem(at: tmpModelURL)
let meta = MLModelMetadata(
    author: "Picktype",
    shortDescription: "14-feature bilingual line-break MERGE/BREAK classifier for PDF reflow.",
    version: "1.0"
)
try classifier.write(to: tmpModelURL, metadata: meta)

let outDir = URL(fileURLWithPath: "/Users/wenkaijie/OCR/LocalOCR/Resources/ml", isDirectory: true)
try fm.createDirectory(at: outDir, withIntermediateDirectories: true)
let compiledURL = outDir.appendingPathComponent("LineBreakReflowClassifier.mlmodelc")
try? fm.removeItem(at: compiledURL)

let tempCompiled = try MLModel.compileModel(at: tmpModelURL)
try fm.copyItem(at: tempCompiled, to: compiledURL)
try? fm.removeItem(at: tempCompiled)
try? fm.removeItem(at: tmpModelURL)
print("Compiled CoreML model to: \(compiledURL.path)")
