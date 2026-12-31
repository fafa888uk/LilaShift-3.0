// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Only HTTPS and bounded responses. Never send a profile or local app inventory to a source.
final class SideloadHTTPS: NSObject, URLSessionDownloadDelegate, Sendable {
    let limit: Int64
    /// Redirect targets must pass this rule. Defaults to
    /// `allowed(_:)`; the shared BoundedDownloader passes its
    /// caller's rule so every consumer enforces its own URL
    /// policy on redirects, not just on the initial URL.
    let validateRedirect: @Sendable (URL) -> Bool
    init(limit: Int64, validateRedirect: @escaping @Sendable (URL) -> Bool = { SideloadHTTPS.allowed($0) }) {
        self.limit = limit
        self.validateRedirect = validateRedirect
        super.init()
    }
    static func allowed(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.isEmpty == false &&
            url.user == nil && url.password == nil && url.fragment == nil
    }
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        guard let url = request.url, validateRedirect(url) else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytes: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten > limit || totalBytesExpectedToWrite > limit { downloadTask.cancel() }
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}
