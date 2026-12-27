// swift-tools-version: 6.3
import PackageDescription

// Third-party notices and source revisions for CotEditor and WFColorCode are in THIRDPARTYNOTICES.md.
let editorSettings: [SwiftSetting] = [
    .strictMemorySafety(),
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("InternalImportsByDefault"),
    .enableUpcomingFeature("MemberImportVisibility"),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
]

let package = Package(
    name: "TypeNBashPackages",
    defaultLocalization: "en",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "TypeNBashPackages", targets: ["TypeNBashPackages"]),
    ],
    dependencies: [
        .package(path: "../swift-markdown-engine"),
        .package(url: "https://github.com/ibrahimcetin/SwiftGitX.git", exact: "0.4.0"),
        .package(url: "https://github.com/sparkle-project/Sparkle.git", from: "2.6.0"),
        // Vendored SwiftTerm 1.99.6 with a local QoS patch; see THIRDPARTYNOTICES.md.
        .package(path: "../SwiftTerm"),
        .package(url: "https://github.com/mgriebling/SwiftMath", from: "1.8.0"),

        // Keep the grammar revisions in sync with the bundled highlight and outline queries.
        .package(url: "https://github.com/tree-sitter/swift-tree-sitter", exact: "0.10.0"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-bash", exact: "0.25.1"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-c", exact: "0.24.2"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-c-sharp", exact: "0.24.0"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-cpp", exact: "0.23.4"),
        .package(url: "https://github.com/1024jp/tree-sitter-css", revision: "c094c8650aebcb653b51152f6cc13853b8db1a6f"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-go", exact: "0.25.0"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-html", exact: "0.23.2"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-java", exact: "0.23.5"),
        .package(url: "https://github.com/1024jp/tree-sitter-javascript", revision: "0f459c8e007c8ab6488577e0877ee27df0ddcdfc"),
        .package(url: "https://github.com/fwcd/tree-sitter-kotlin", exact: "0.3.8"),
        .package(url: "https://github.com/1024jp/tree-sitter-latex", revision: "e27d10e475cb091fb15df58a0d055ff6464e6024"),
        .package(url: "https://github.com/1024jp/tree-sitter-lua", revision: "2dd49fe55355fadbf6be2f733b4957646bb96fe6"),
        .package(url: "https://github.com/tree-sitter-grammars/tree-sitter-make", exact: "1.1.1"),
        .package(url: "https://github.com/tree-sitter-grammars/tree-sitter-markdown", exact: "0.5.4"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-php", exact: "0.25.2"),
        .package(url: "https://github.com/1024jp/tree-sitter-python", revision: "42b752e6e26c901f39e96fb0163bbdd4a36058a4"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-ruby", exact: "0.23.1"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-rust", exact: "0.24.2"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-scala", exact: "0.26.14"),
        .package(url: "https://github.com/DerekStride/tree-sitter-sql", revision: "2d088525f3f986108d969dab526a0d7129281e24"),
        .package(url: "https://github.com/alex-pinkus/tree-sitter-swift", revision: "31d17fe7e818a2048c808b5c6fdc2dc792f4f5b5"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-typescript", exact: "0.23.2"),
    ],
    targets: [
        .target(
            name: "TypeNBashPackages",
            dependencies: [
                "ColorCode", "Defaults", "Invisible", "LineEnding", "RegexHighlighting",
                "StringUtils", "SyntaxFormat", "SyntaxParsers", "TextEditing", "TextFind",
                "URLUtils", "ValueRange",
                .product(name: "MarkdownEngine", package: "swift-markdown-engine"),
                .product(name: "MarkdownEngineLatex", package: "swift-markdown-engine"),
                .product(name: "SwiftGitX", package: "SwiftGitX"),
                .product(name: "Sparkle", package: "Sparkle"),
                .product(name: "SwiftTerm", package: "SwiftTerm"),
                .product(name: "SwiftMath", package: "SwiftMath"),
            ]
        ),
        .target(name: "ColorCode"),
        .target(name: "Defaults", swiftSettings: editorSettings),
        .target(name: "Invisible", swiftSettings: editorSettings),
        .target(name: "LineEnding", dependencies: ["StringUtils", "ValueRange"], swiftSettings: editorSettings),
        .target(name: "RegexHighlighting", swiftSettings: editorSettings),
        .target(name: "StringUtils", resources: [.process("Resources")], swiftSettings: editorSettings),
        .target(name: "TextEditing", dependencies: ["StringUtils"], swiftSettings: editorSettings),
        .target(name: "TextFind", dependencies: ["StringUtils", "ValueRange"], swiftSettings: editorSettings),
        .target(name: "URLUtils", swiftSettings: editorSettings),
        .target(name: "ValueRange", swiftSettings: editorSettings),
        .target(name: "SyntaxFormat", dependencies: ["StringUtils"], swiftSettings: editorSettings),
        .target(
            name: "SyntaxParsers",
            dependencies: [
                "SyntaxFormat", "StringUtils", "ValueRange",
                .product(name: "SwiftTreeSitter", package: "swift-tree-sitter"),
                .product(name: "SwiftTreeSitterLayer", package: "swift-tree-sitter"),
                .product(name: "TreeSitterBash", package: "tree-sitter-bash"),
                .product(name: "TreeSitterC", package: "tree-sitter-c"),
                .product(name: "TreeSitterCPP", package: "tree-sitter-cpp"),
                .product(name: "TreeSitterCSharp", package: "tree-sitter-c-sharp"),
                .product(name: "TreeSitterCSS", package: "tree-sitter-css"),
                .product(name: "TreeSitterGo", package: "tree-sitter-go"),
                .product(name: "TreeSitterHTML", package: "tree-sitter-html"),
                .product(name: "TreeSitterJava", package: "tree-sitter-java"),
                .product(name: "TreeSitterJavaScript", package: "tree-sitter-javascript"),
                .product(name: "TreeSitterKotlin", package: "tree-sitter-kotlin"),
                .product(name: "TreeSitterLatex", package: "tree-sitter-latex"),
                .product(name: "TreeSitterLua", package: "tree-sitter-lua"),
                .product(name: "TreeSitterMake", package: "tree-sitter-make"),
                .product(name: "TreeSitterMarkdown", package: "tree-sitter-markdown"),
                .product(name: "TreeSitterPHP", package: "tree-sitter-php"),
                .product(name: "TreeSitterPython", package: "tree-sitter-python"),
                .product(name: "TreeSitterRuby", package: "tree-sitter-ruby"),
                .product(name: "TreeSitterRust", package: "tree-sitter-rust"),
                .product(name: "TreeSitterScala", package: "tree-sitter-scala"),
                .product(name: "TreeSitterSql", package: "tree-sitter-sql"),
                .product(name: "TreeSitterSwift", package: "tree-sitter-swift"),
                .product(name: "TreeSitterTypeScript", package: "tree-sitter-typescript"),
            ],
            resources: [.copy("Queries")],
            swiftSettings: editorSettings
        ),
    ]
)
