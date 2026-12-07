public enum ItineraryRoadRoutes {
    @MainActor
    public static func load(
        _ legs: [MapRouteLeg],
        resolve: @escaping @MainActor @Sendable (MapRouteLeg) async throws -> [Coordinate],
        onResult: (MapRouteLeg, Result<[Coordinate], Error>) -> Bool
    ) async {
        await withTaskGroup(of: (MapRouteLeg, Result<[Coordinate], Error>).self) { group in
            var remaining = legs.makeIterator()

            func enqueueNext() {
                guard !Task.isCancelled, let leg = remaining.next() else { return }
                group.addTask {
                    do {
                        try Task.checkCancellation()
                        return (leg, .success(try await resolve(leg)))
                    } catch {
                        return (leg, .failure(error))
                    }
                }
            }

            for _ in 0..<min(3, legs.count) { enqueueNext() }

            var acceptsNewRequests = true
            while let (leg, result) = await group.next() {
                guard !Task.isCancelled else {
                    group.cancelAll()
                    return
                }
                // Let in-flight results display even when a limit stops the queue.
                let shouldContinue = onResult(leg, result)
                acceptsNewRequests = acceptsNewRequests && shouldContinue
                if acceptsNewRequests { enqueueNext() }
            }
        }
    }
}
