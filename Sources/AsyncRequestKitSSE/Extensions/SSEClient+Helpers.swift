import Foundation

extension SSEClient {
    func resolvePathURL(_ path: String) throws -> URL {
        if let url = URL(string: path), url.scheme != nil {
            return url
        }

        guard var baseComponents = URLComponents(
            url: context.baseURL,
            resolvingAgainstBaseURL: false
        ) else {
            throw URLError(.badURL)
        }

        let relativeReference = RelativePathReference(path)
        baseComponents.percentEncodedPath = relativeReference.resolvedPath(
            against: baseComponents.percentEncodedPath
        )

        var queryItems = baseComponents.queryItems ?? []
        if !relativeReference.queryItems.isEmpty {
            queryItems.append(contentsOf: relativeReference.queryItems)
        }
        baseComponents.queryItems = queryItems.isEmpty ? nil : queryItems

        guard let url = baseComponents.url else {
            throw URLError(.badURL)
        }

        return url
    }

    func applyingContext(to request: URLRequest) -> URLRequest {
        var request = request
        request.url = request.url.flatMap { try? appendContextQueryItems(to: $0) } ?? request.url
        request.allHTTPHeaderFields = mergedHeaders(base: context.headers, overlay: request.allHTTPHeaderFields ?? [:])
        return request
    }

    func appendContextQueryItems(to url: URL) throws -> URL {
        guard !context.queryItems.isEmpty else {
            return url
        }

        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw URLError(.badURL)
        }

        var items = components.queryItems ?? []
        items.append(contentsOf: context.queryItems)
        components.queryItems = items

        guard let resolved = components.url else {
            throw URLError(.badURL)
        }

        return resolved
    }

    func mergedHeaders(
        base: [String: String],
        overlay: [String: String]
    ) -> [String: String] {
        base.merging(overlay) { _, overlay in overlay }
    }
}

private struct RelativePathReference {
    let rawPath: String
    let queryItems: [URLQueryItem]

    init(_ path: String) {
        let pathParts = path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        rawPath = String(pathParts.first ?? "")

        let rawQuery = pathParts.count > 1 ? String(pathParts[1]) : nil
        let pathWithQuery: String
        if let rawQuery {
            pathWithQuery = rawPath + "?\(rawQuery)"
        } else {
            pathWithQuery = rawPath
        }

        let components = URLComponents(string: pathWithQuery)
        queryItems = components?.queryItems ?? []
    }

    func resolvedPath(against basePath: String) -> String {
        let normalizedPath = rawPath.hasPrefix("/") ? String(rawPath.dropFirst()) : rawPath
        guard !rawPath.isEmpty else {
            return basePath
        }

        return basePath.ssePathPrefix + normalizedPath
    }
}

private extension String {
    var ssePathPrefix: String {
        if isEmpty || self == "/" {
            return "/"
        }

        return hasSuffix("/") ? self : self + "/"
    }
}
