import BobukCore
// Where SwiftKey keeps its data files, through BobukKit's `AppPaths`: `~/Library/Application Support/SwiftKey/<name>`,
// or `<$SWIFTKEY_CONFIG>.<name>` next to an overridden config file, so manual checks and tests never
// read or change the real files and two overrides in one folder never share one.
import Foundation
import SwiftKeyCore

extension AppPaths {
    static func ting(environment: [String: String] = ProcessInfo.processInfo.environment,
                     home: URL = FileManager.default.homeDirectoryForCurrentUser) -> AppPaths {
        AppPaths(supportFolder: "SwiftKey", configFolder: "ting", overrideVariable: "SWIFTKEY_CONFIG",
                 environment: environment, home: home)
    }
}
