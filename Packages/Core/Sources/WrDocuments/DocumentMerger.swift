import WrModels

// MARK: - Merge

/// Merges the local and the backend copy of a document. Mirrors `DocumentMerger` of the Compose
/// app: steps are matched by id and the newer one wins (local wins ties and missing times),
/// steps found on one side only are kept, and the metadata (title, folder, favorite...) comes
/// from the copy updated last.
public enum DocumentMerger {
    public static func merge(local: WrDocument?, remote: WrDocument?) -> WrDocument? {
        guard let local else { return remote }
        guard let remote else { return local }

        let localSteps = Dictionary(local.content.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let remoteSteps = Dictionary(remote.content.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var merged: [StoryStep] = []
        for id in Set(localSteps.keys).union(remoteSteps.keys) {
            switch (localSteps[id], remoteSteps[id]) {
            case let (local?, remote?):
                let localTime = local.lastUpdatedAt ?? .max
                let remoteTime = remote.lastUpdatedAt ?? 0
                merged.append(localTime >= remoteTime ? local : remote)
            case let (local?, nil):
                merged.append(local)
            case let (nil, remote?):
                merged.append(remote)
            case (nil, nil):
                break
            }
        }

        var base = local.lastUpdatedAt >= remote.lastUpdatedAt ? local : remote
        base.content = merged.sorted { $0.position < $1.position }
        return base
    }
}
