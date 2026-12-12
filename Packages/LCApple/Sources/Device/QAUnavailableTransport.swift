import Application
// DEBUG only: fault injection is for tests and the `-qaUnavailable` launch mode, never a release build.
#if DEBUG
import Domain
import Foundation

/// V-D2: wraps the app layer's transport and adds the notices `-qaUnavailable` names (CommuterCore `QAUnavailable`) to the
/// answers it names, so the provider reads them exactly as it reads the broker's: the R208 refusal, the R316 partial
/// answer, the R212 board notice. Only a 200 from a named station's `/arrivals` or `/board` is touched; every other call,
/// and every error, is the broker's answer as it came.
public final class QAUnavailableTransport: HTTPTransport {
    private let base: any HTTPTransport
    public let qa: QAUnavailable

    public init(base: any HTTPTransport, qa: QAUnavailable) {
        self.base = base
        self.qa = qa
    }

    public func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let (body, response) = try await base.data(for: request)
        let path = request.url?.path ?? ""
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, qa.applies(toPath: path), let url = http.url ?? request.url
        else { return (body, response) }
        if path.hasSuffix("/board") { return (qa.boardBody(body), response) }
        var fields: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            if let k = key as? String, let v = value as? String { fields[k] = v }
        }
        let added = qa.headers { http.value(forHTTPHeaderField: $0) }
        for (name, value) in added {
            // One spelling per header: the broker's own key (any case) is replaced, not doubled.
            fields = fields.filter { $0.key.caseInsensitiveCompare(name) != .orderedSame }
            fields[name] = value
        }
        guard let edited = HTTPURLResponse(url: url, statusCode: http.statusCode, httpVersion: nil, headerFields: fields) else {
            return (body, response)
        }
        return (body, edited)
    }
}
#endif
