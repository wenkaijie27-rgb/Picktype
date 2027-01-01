import Foundation
import Testing
@testable import LocalOCRCore

@Suite("v2.5.0 Phase 2 Model Storage Vault & CoreML/LaMa Reliability Tests")
struct Phase2ModelStorageV25Tests {
    @Test("CoreMLPackageMaterializer dereferences double-chained HF symlinks inside symlinked models/ root and validates dangling weights")
    func coreMLDoubleChainedSymlinksAndValidation() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("picktype_p2_cml_\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let realModels = root.appendingPathComponent("ext/ocr-models", isDirectory: true)
        let linkModels = root.appendingPathComponent("models", isDirectory: true)
        let hub = realModels.appendingPathComponent("hub", isDirectory: true)
        let centralBlobDir = hub.appendingPathComponent("blobs/fe", isDirectory: true)
        let repo = hub.appendingPathComponent("models--mlboydaisuke--LaMa-CoreML", isDirectory: true)
        let repoBlobs = repo.appendingPathComponent("blobs", isDirectory: true)
        let pkg = repo.appendingPathComponent("snapshots/abc123/LaMa.mlpackage", isDirectory: true)
        let coreMLDir = pkg.appendingPathComponent("Data/com.apple.CoreML", isDirectory: true)
        let weightsDir = coreMLDir.appendingPathComponent("weights", isDirectory: true)

        try fm.createDirectory(at: centralBlobDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: repoBlobs, withIntermediateDirectories: true)
        try fm.createDirectory(at: weightsDir, withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: linkModels.path, withDestinationPath: realModels.path)

        let manifestContent = Data("{\"fileFormatVersion\":\"1.0.0\"}".utf8)
        let specContent = Data("FAKE_MODEL_SPEC".utf8)
        let weightContent = Data("FAKE_WEIGHT_BIN_BYTES_123456".utf8)

        try manifestContent.write(to: repoBlobs.appendingPathComponent("manifest_sha"))
        try specContent.write(to: centralBlobDir.appendingPathComponent("spec_central"))
        try weightContent.write(to: centralBlobDir.appendingPathComponent("weight_central"))

        // Double-chained relative symlinks exactly matching huggingface_hub 2.x on external volume
        try fm.createSymbolicLink(atPath: repoBlobs.appendingPathComponent("spec_sha").path, withDestinationPath: "../../blobs/fe/spec_central")
        try fm.createSymbolicLink(atPath: repoBlobs.appendingPathComponent("weight_sha").path, withDestinationPath: "../../blobs/fe/weight_central")
        try fm.createSymbolicLink(atPath: pkg.appendingPathComponent("Manifest.json").path, withDestinationPath: "../../../blobs/manifest_sha")
        try fm.createSymbolicLink(atPath: coreMLDir.appendingPathComponent("model.mlmodel").path, withDestinationPath: "../../../../../blobs/spec_sha")
        try fm.createSymbolicLink(atPath: weightsDir.appendingPathComponent("weight.bin").path, withDestinationPath: "../../../../../../blobs/weight_sha")

        let pkgViaSymlink = linkModels
            .appendingPathComponent("hub/models--mlboydaisuke--LaMa-CoreML/snapshots/abc123/LaMa.mlpackage", isDirectory: true)
        let adapter = CoreMLRuntimeAdapter()
        #expect(adapter.validate(pkgViaSymlink).ok == true)

        let fpBefore = CoreMLPackageMaterializer.contentFingerprint(for: pkgViaSymlink)
        let materialized = try CoreMLPackageMaterializer.materializeMLPackage(at: pkgViaSymlink)
        defer { try? fm.removeItem(at: materialized.deletingLastPathComponent()) }

        let matWeight = materialized.appendingPathComponent("Data/com.apple.CoreML/weights/weight.bin")
        let vals = try matWeight.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
        #expect(vals.isSymbolicLink == false)
        #expect(vals.isRegularFile == true)
        #expect(try Data(contentsOf: matWeight) == weightContent)
        #expect(CoreMLPackageMaterializer.contentFingerprint(for: materialized) == fpBefore)

        // Removing central blob must make validate() fail cleanly instead of crashing at compile time
        try fm.removeItem(at: centralBlobDir.appendingPathComponent("weight_central"))
        let brokenCheck = adapter.validate(pkgViaSymlink)
        #expect(brokenCheck.ok == false)
        #expect(brokenCheck.message?.contains("weight.bin") == true)
    }

    @Test("SpeechModelKind.materialize copies shared blobs through symlinked models/ root without breaking links")
    func speechMaterializeSymlinkedRoot() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("picktype_p2_speech_\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let realModels = root.appendingPathComponent("ext/models", isDirectory: true)
        let linkModels = root.appendingPathComponent("models", isDirectory: true)
        let blobDir = realModels.appendingPathComponent("blobs", isDirectory: true)
        let snap = realModels.appendingPathComponent("hub/models--org--asr/snapshots/v1", isDirectory: true)
        let dest = root.appendingPathComponent("out-asr", isDirectory: true)

        try fm.createDirectory(at: blobDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: snap, withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: linkModels.path, withDestinationPath: realModels.path)

        let shared = blobDir.appendingPathComponent("shared_blob")
        try Data("SHARED_BYTES".utf8).write(to: shared)
        try fm.createSymbolicLink(atPath: snap.appendingPathComponent("a.bin").path, withDestinationPath: "../../../../blobs/shared_blob")
        try fm.createSymbolicLink(atPath: snap.appendingPathComponent("b.bin").path, withDestinationPath: "../../../../blobs/shared_blob")

        let snapViaLink = linkModels.appendingPathComponent("hub/models--org--asr/snapshots/v1", isDirectory: true)
        try SpeechModelKind.materialize(snapshot: snapViaLink, into: dest)

        #expect(try Data(contentsOf: dest.appendingPathComponent("a.bin")) == Data("SHARED_BYTES".utf8))
        #expect(try Data(contentsOf: dest.appendingPathComponent("b.bin")) == Data("SHARED_BYTES".utf8))
        #expect(fm.fileExists(atPath: shared.path))
    }

    @Test("LocalModelScanner.decodeHFRepoID splits only the first double-dash")
    func decodeHFRepoIDFirstSeparatorOnly() {
        #expect(LocalModelScanner.decodeHFRepoID(fromFolderName: "mlx-community--Hy-MT2-1.8B-4bit") == "mlx-community/Hy-MT2-1.8B-4bit")
        #expect(LocalModelScanner.decodeHFRepoID(fromFolderName: "org--foo--bar") == "org/foo--bar")
        #expect(LocalModelScanner.decodeHFRepoID(fromFolderName: "single") == "single")
    }

    @Test("ModelStorageVault multi-root scan, offline volume detection, and accidental re-download prevention")
    func multiRootScanAndOfflineGuard() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("picktype_p2_vault_\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let primary = root.appendingPathComponent("primary", isDirectory: true)
        let extra = root.appendingPathComponent("extra", isDirectory: true)

        // Put one MLX model in primary, another in extra
        let snapA = primary.appendingPathComponent("hub/models--mlx-community--Alpha-OCR/snapshots/s1", isDirectory: true)
        let snapB = extra.appendingPathComponent("hub/models--mlx-community--Beta-VL/snapshots/s2", isDirectory: true)
        try fm.createDirectory(at: snapA, withIntermediateDirectories: true)
        try fm.createDirectory(at: snapB, withIntermediateDirectories: true)
        for s in [snapA, snapB] {
            try Data("{}".utf8).write(to: s.appendingPathComponent("config.json"))
            try Data("w".utf8).write(to: s.appendingPathComponent("model.safetensors"))
        }

        let scanned = LocalModelScanner.scan(modelRoots: [primary, extra], primaryModelsDir: primary)
        #expect(scanned.contains(id: "mlx-community/Alpha-OCR"))
        #expect(scanned.contains(id: "mlx-community/Beta-VL"))

        let locB = ModelLocator.locate(id: "mlx-community/Beta-VL", role: .fineOCR, modelRoots: [primary, extra], speechRoots: [])
        #expect(locB?.resolvingSymlinksInPath().path == snapB.resolvingSymlinksInPath().path)

        // Offline volume check
        let offlineURL = URL(fileURLWithPath: "/Volumes/PicktypeMissingDiskXYZ/ocr-models", isDirectory: true)
        let health = ModelStorageVault.inspectHealth(of: offlineURL)
        #expect(health == .volumeOffline(expectedPath: offlineURL.path, volumeName: "PicktypeMissingDiskXYZ"))

        // Dangling symlink check
        let brokenLink = root.appendingPathComponent("broken-link")
        try fm.createSymbolicLink(atPath: brokenLink.path, withDestinationPath: "/nonexistent/target/dir")
        let brokenHealth = ModelStorageVault.inspectHealth(of: brokenLink)
        #expect(brokenHealth.isOfflineOrBroken == true)

        // ModelResolver must NOT return .byIDOnly when storage is offline
        let resolved = ModelResolver.resolve(
            role: .fineOCR,
            selectedID: "mlx-community/Missing-Big-Model",
            previousID: nil,
            hasOfflineStorage: true,
            offlineStorageName: "MacMiniExt",
            locate: { _ in nil },
            validate: { _, _ in .passed }
        )
        #expect(resolved.model?.origin != .byIDOnly)
        #expect(resolved.notice?.localizedText(.zhHans).contains("MacMiniExt") == true)
    }

    @Test("ModelInstaller.pinSharedBlobLinks stays relative & uninstallModel preserves blobs used by previous/")
    func relativeRollbackLinksAndGCProtection() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("picktype_p2_gc_\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let modelsDir = root.appendingPathComponent("models", isDirectory: true)
        let hub = modelsDir.appendingPathComponent("hub", isDirectory: true)
        let sharedBlobDir = hub.appendingPathComponent("blobs/aa", isDirectory: true)
        let sharedBlob = sharedBlobDir.appendingPathComponent("aa111")
        let prevRepo = modelsDir.appendingPathComponent("previous/models--org--m@v1", isDirectory: true)
        let prevBlobs = prevRepo.appendingPathComponent("blobs", isDirectory: true)
        let prevSnap = prevRepo.appendingPathComponent("snapshots/v1", isDirectory: true)
        let curRepo = hub.appendingPathComponent("models--org--m", isDirectory: true)
        let curBlobs = curRepo.appendingPathComponent("blobs", isDirectory: true)
        let curSnap = curRepo.appendingPathComponent("snapshots/v2", isDirectory: true)

        for d in [sharedBlobDir, prevBlobs, prevSnap, curBlobs, curSnap] {
            try fm.createDirectory(at: d, withIntermediateDirectories: true)
        }
        try Data("SHARED_MODEL_DATA".utf8).write(to: sharedBlob)

        try fm.createSymbolicLink(atPath: prevBlobs.appendingPathComponent("b1").path, withDestinationPath: "../../blobs/aa/aa111")
        try fm.createSymbolicLink(atPath: prevSnap.appendingPathComponent("model.onnx").path, withDestinationPath: "../../blobs/b1")
        ModelInstallerCompat.pin(in: prevRepo, hub: hub)

        let linkTarget = try fm.destinationOfSymbolicLink(atPath: prevBlobs.appendingPathComponent("b1").path)
        #expect(linkTarget == "../../../hub/blobs/aa/aa111")

        // Current model references the SAME shared blob
        try fm.createSymbolicLink(atPath: curBlobs.appendingPathComponent("b1").path, withDestinationPath: "../../blobs/aa/aa111")
        try fm.createSymbolicLink(atPath: curSnap.appendingPathComponent("model.onnx").path, withDestinationPath: "../../blobs/b1")

        let curModel = DiscoveredModel(
            id: "org/m",
            displayName: "m",
            role: .inpaint,
            runtime: .onnx,
            location: .hfCache,
            path: curSnap.path,
            sizeMB: 1
        )
        _ = try ModelStorageManager.uninstallModel(curModel, modelsRoot: modelsDir, mode: .permanentDelete)

        // Central blob MUST survive because models/previous/ still references it!
        #expect(fm.fileExists(atPath: sharedBlob.path))

        // Relocating the entire models/ folder keeps the rollback symlink working!
        let movedModels = root.appendingPathComponent("moved-models", isDirectory: true)
        try fm.moveItem(at: modelsDir, to: movedModels)
        let movedPrevFile = movedModels.appendingPathComponent("previous/models--org--m@v1/snapshots/v1/model.onnx")
        #expect(try Data(contentsOf: movedPrevFile) == Data("SHARED_MODEL_DATA".utf8))
    }

    @Test("ModelTrialRecord.autoClearIfBuildChanged clears stale failures after upgrade")
    func modelTrialAutoClear() {
        let suite = "localocr.p2.trial.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { return }
        defer { defaults.removePersistentDomain(forName: suite) }

        ModelTrialRecord.recordFailure(id: "mlboydaisuke/LaMa-CoreML", reason: "weight.bin missing", defaults: defaults)
        ModelTrialRecord.autoClearIfBuildChanged(currentBuild: "27", defaults: defaults)
        #expect(ModelTrialRecord.failure(for: "mlboydaisuke/LaMa-CoreML", defaults: defaults) == nil)

        ModelTrialRecord.recordFailure(id: "mlboydaisuke/LaMa-CoreML", reason: "real failure", defaults: defaults)
        ModelTrialRecord.autoClearIfBuildChanged(currentBuild: "27", defaults: defaults)
        #expect(ModelTrialRecord.failure(for: "mlboydaisuke/LaMa-CoreML", defaults: defaults) == "real failure")

        ModelTrialRecord.autoClearIfBuildChanged(currentBuild: "28", defaults: defaults)
        #expect(ModelTrialRecord.failure(for: "mlboydaisuke/LaMa-CoreML", defaults: defaults) == nil)
    }
}

private enum ModelInstallerCompat {
    static func pin(in repo: URL, hub: URL) {
        ModelInstallPipeline.pinSharedBlobLinks(in: repo, hub: hub)
    }
}
