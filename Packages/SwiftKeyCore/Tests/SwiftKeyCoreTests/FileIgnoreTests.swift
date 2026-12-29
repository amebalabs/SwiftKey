import Foundation
import Testing
@testable import SwiftKeyCore

/// An in-memory tree for GitIgnoreMatcher: files with their text, folders as a set.
private func memoryFileSystem(files: [String: String], folders: Set<String> = []) -> GitIgnoreMatcher.FileSystem {
    GitIgnoreMatcher.FileSystem(
        exists: { files[$0] != nil || folders.contains($0) },
        isFolder: { folders.contains($0) },
        read: { files[$0] })
}

@Suite struct LaunchaIgnorePatternsTests {
    let home = "/Users/me"

    @Test func nameWithoutSlashMatchesAtAnyDepth() {
        let list = LaunchaIgnorePatterns(["node_modules", "*.tmp"], home: home)
        #expect(list.ignores("/Users/me/Projects/app/node_modules/react/index.js"))
        #expect(list.ignores("/Users/me/Projects/app/node_modules"))
        #expect(list.ignores("/Users/me/notes/draft.tmp"))
        #expect(list.ignores("/Users/me/build.tmp/out.txt"))
        #expect(!list.ignores("/Users/me/Projects/app/node_modules_backup.txt"))
        #expect(!list.ignores("/Users/me/notes/draft.tmpl"))
    }

    @Test func patternWithSlashMatchesFromHome() {
        let list = LaunchaIgnorePatterns(["Projects/old", "/Archive/2019", "**/tmp/**", "Library/Application Support/**"], home: home)
        #expect(list.ignores("/Users/me/Projects/old/a.txt"))
        #expect(list.ignores("/Users/me/Projects/old"))
        #expect(!list.ignores("/Users/me/Work/Projects/old/a.txt"), "a slash anchors the pattern at home")
        #expect(list.ignores("/Users/me/Archive/2019/a.txt"))
        #expect(list.ignores("/Users/me/Projects/x/tmp/a.txt"), "**/ matches at any depth")
        #expect(!list.ignores("/Users/me/Projects/x/tmp"), "tmp/** matches what is inside, not the folder")
        #expect(list.ignores("/Users/me/Library/Application Support/x.plist"))
        #expect(!list.ignores("/Users/me/iCloud/Library/Application Support/x.plist"))
        #expect(!list.ignores("/Users/other/Projects/old/a.txt"), "paths outside home are never ignored")
    }

    @Test func middleDoubleStarMatchesAnyFolders() {
        let list = LaunchaIgnorePatterns(["**/Mobile Documents/**/PreferenceSync/**"], home: home)
        #expect(list.ignores("/Users/me/Library/Mobile Documents/com~apple~CloudDocs/a/b/PreferenceSync/x"))
        #expect(list.ignores("/Users/me/Mobile Documents/PreferenceSync/x"), "** may match no folder")
        #expect(!list.ignores("/Users/me/Mobile Documents/a/Preferences/x"))
    }

    @Test func foldersOnlyAndNegation() {
        let list = LaunchaIgnorePatterns(["build/", "*.log", "!keep.log", "logs/", "!logs/keep.txt"], home: home)
        #expect(list.ignores("/Users/me/app/build/out.o"))
        #expect(list.ignores("/Users/me/app/build", isFolder: { true }))
        #expect(!list.ignores("/Users/me/app/build", isFolder: { false }), "build/ is not a file named build")
        #expect(list.ignores("/Users/me/app/run.log"))
        #expect(!list.ignores("/Users/me/app/keep.log"), "! re-includes")
        #expect(list.ignores("/Users/me/logs/keep.txt"), "nothing inside an ignored folder comes back")
    }

    @Test func caseAndAccentsNeverDiffer() {
        let list = LaunchaIgnorePatterns(["**/[Cc]ache/**", "Build", "Résumés"], home: home)
        #expect(list.ignores("/Users/me/a/CACHE/b"))
        #expect(list.ignores("/Users/me/app/build/out.o"))
        let decomposed = "/Users/me/Re\u{301}sume\u{301}s/cv.pdf"
        #expect(list.ignores(decomposed), "a name in decomposed form matches a typed precomposed pattern")
    }

    @Test func questionMarkClassesAndEscapes() {
        let list = LaunchaIgnorePatterns(["v?.log", "[0-9]*.bak", "\\*literal", "\\#hash"], home: home)
        #expect(list.ignores("/Users/me/v1.log"))
        #expect(!list.ignores("/Users/me/v10.log"))
        #expect(list.ignores("/Users/me/2024.bak"))
        #expect(!list.ignores("/Users/me/old.bak"))
        #expect(list.ignores("/Users/me/*literal"))
        #expect(!list.ignores("/Users/me/xliteral"))
        #expect(list.ignores("/Users/me/#hash"))
    }

    @Test func commentsBlanksAndProblems() {
        let list = LaunchaIgnorePatterns(["# deps", "", "   ", "dist/", "**/[tmp", "bad\\", "!"], home: home)
        #expect(list.ignores("/Users/me/app/dist/main.js"))
        #expect(list.problems.map(\.pattern) == ["**/[tmp", "bad\\", "!"])
        #expect(list.problems.first?.description == "“**/[tmp” has an unclosed [. It is skipped.")
        #expect(list.problems.last?.message == "is not a pattern")
        #expect(!list.ignores("/Users/me/[tmp/a"))
    }

    @Test func emptyListIgnoresNothing() {
        let list = LaunchaIgnorePatterns(["# only a comment"], home: home)
        #expect(list.isEmpty)
        #expect(!list.ignores("/Users/me/node_modules/a"))
    }
}

@Suite struct GitIgnoreTests {
    @Test func parsesNegationFoldersOnlyAnchorsAndEscapes() {
        let rules = GitIgnoreRule.parse(["# comment", "build/", "/root.txt", "!keep.log", "\\#hash", "docs/*.md",
                                         "trailing\\ ", "", "   ", "broken\\"].joined(separator: "\n"))
        #expect(rules.count == 6)
        #expect(rules[5].matches(["trailing "], isFolder: { false }), "an escaped trailing space stays")
        #expect(rules[0].foldersOnly && !rules[0].anchored)
        #expect(rules[1].anchored && !rules[1].negated)
        #expect(rules[2].negated)
        #expect(!rules[3].negated)
        #expect(rules[4].anchored)
    }

    @Test func followsGitPrecedence() {
        let fs = memoryFileSystem(files: [
            "/r/.git": "",
            "/r/.gitignore": "*.log\n!keep.log\n/out\nbuild/\ndocs/**/*.tmp\n",
            "/r/sub/.gitignore": "!again.log\nlocal.txt\n",
            "/r/.git/info/exclude": "secret.txt\n",
            "/global": "*.swp\n",
        ], folders: ["/r/app/build", "/r/build", "/r/.git"])
        let git = GitIgnoreMatcher(globalExcludesFile: "/global", fileSystem: fs)
        #expect(git.ignores("/r/a.log"))
        #expect(!git.ignores("/r/keep.log"))
        #expect(!git.ignores("/r/sub/again.log"), "a deeper file re-includes")
        #expect(git.ignores("/r/sub/local.txt"))
        #expect(!git.ignores("/r/local.txt"), "a deeper file's rules stay in its folder")
        #expect(git.ignores("/r/out/x.txt"))
        #expect(!git.ignores("/r/sub/out/x.txt"), "/out is anchored at its file's folder")
        #expect(git.ignores("/r/app/build/main.o"))
        #expect(git.ignores("/r/build"), "build/ matches the folder")
        #expect(!git.ignores("/r/app/build.txt"))
        #expect(git.ignores("/r/docs/a/b/c.tmp"))
        #expect(git.ignores("/r/secret.txt"), ".git/info/exclude counts")
        #expect(git.ignores("/r/x.swp"), "the global excludes file counts")
        #expect(git.ignores("/r/.git/config"))
        #expect(!git.ignores("/elsewhere/a.log"), "outside a repository nothing is ignored")
    }

    @Test func ignoredFolderCannotBeReincluded() {
        let fs = memoryFileSystem(files: ["/r/.git": "", "/r/.gitignore": "node_modules\n!node_modules/keep.js\n"])
        let git = GitIgnoreMatcher(globalExcludesFile: nil, fileSystem: fs)
        #expect(git.ignores("/r/node_modules/keep.js"), "Git cannot re-include a file of an excluded folder")
    }

    @Test func nearestRepositoryWinsAndCaseIsIgnored() {
        let fs = memoryFileSystem(files: [
            "/r/.git": "", "/r/.gitignore": "*.LOG\nvendor\n",
            "/r/vendor/lib/.git": "", "/r/vendor/lib/.gitignore": "",
        ])
        let git = GitIgnoreMatcher(globalExcludesFile: nil, fileSystem: fs)
        #expect(git.ignores("/r/App.log"))
        #expect(!git.ignores("/r/vendor/lib/a.log"), "a nested repository has its own rules")
    }

    @Test func readsEachFileOnce() {
        final class Reads: @unchecked Sendable {
            let lock = NSLock()
            var count = 0
        }
        let reads = Reads()
        let files = ["/r/.git": "", "/r/.gitignore": "*.o\n"]
        let fs = GitIgnoreMatcher.FileSystem(
            exists: { files[$0] != nil }, isFolder: { _ in false },
            read: { path in reads.lock.withLock { reads.count += 1 }; return files[path] })
        let git = GitIgnoreMatcher(globalExcludesFile: nil, fileSystem: fs)
        for index in 0..<100 { _ = git.ignores("/r/src/f\(index).o") }
        #expect(reads.count == 2, ".gitignore and info/exclude, once each")
    }
}

@Suite struct GitGlobalExcludesTests {
    @Test func takesTheLastExcludesFileOfCore() {
        let files = [
            "/h/.config/git/config": "[core]\n\texcludesFile = ~/xdg-ignore\n",
            "/h/.gitconfig": "[user]\n\tname = A\n[core]\n\teditor = vim\n\texcludesfile = \"~/.gitignore_global\" ; note\n[alias]\n\texcludesfile = no\n",
        ]
        #expect(GitGlobalExcludes.path(home: "/h", read: { files[$0] }) == "/h/.gitignore_global")
    }

    @Test func fallsBackToXDGIgnore() {
        #expect(GitGlobalExcludes.path(home: "/h", read: { _ in nil }) == "/h/.config/git/ignore")
        #expect(GitGlobalExcludes.path(home: "/h", xdgConfigHome: "/x", read: { _ in nil }) == "/x/git/ignore")
        let files = ["/x/git/config": "[core]\nexcludesFile = /abs/ignore # comment\n"]
        #expect(GitGlobalExcludes.path(home: "/h", xdgConfigHome: "/x", read: { files[$0] }) == "/abs/ignore")
    }
}

@Suite struct LaunchaIgnoreConfigTests {
    @Test func defaultsAndRoundTrip() throws {
        let old = try JSONDecoder().decode(LaunchaSettings.self, from: Data(#"{"calculator": false}"#.utf8))
        #expect(old.ignore.isEmpty)
        #expect(!old.respectGitignore)
        #expect(!old.fileLayoutSwap)
        var settings = LaunchaSettings()
        settings.ignore = ["# deps", "node_modules", "**/tmp/**"]
        settings.respectGitignore = true
        settings.fileLayoutSwap = true
        let decoded = try JSONDecoder().decode(LaunchaSettings.self, from: JSONEncoder().encode(settings))
        #expect(decoded == settings)
    }
}
