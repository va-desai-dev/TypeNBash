# TypeNBash third-party notices

## Local editor sources

TypeNBash includes selected files from [CotEditor at 358569c2](https://github.com/coteditor/CotEditor/tree/358569c2cbfc2a883edda95a9229a3b4fd201fe7/Packages) under the Apache License 2.0. Copyright © 2004–2009 nakamuxu, © 2011, 2014 usami-k, © 2013–2026 1024jp. Individual files retain their original notices.

| Upstream package | Modules included in TypeNBashPackages |
| --- | --- |
| EditorCore | Defaults, Invisible, LineEnding, StringUtils, TextEditing, TextFind, URLUtils, ValueRange |
| MacUI | RegexHighlighting |
| Syntax | SyntaxFormat and SyntaxParsers, including the Tree-sitter queries |

TypeNBash supplies its own package manifest, adds attribution headers and omits unused sources, development tools and plugins. The application also includes adapted CotEditor editor views and syntax definitions. The bundled license is in `CotEditor-License.txt`.

The ColorCode module includes the AppKit and color parsing sources from [WFColorCode 3.0.1](https://github.com/1024jp/WFColorCode/tree/f261a91c064cdc9ab5271e3466c9faf5d358dc7b). Copyright © 2014–2024 1024jp. The bundled MIT license is in `WFColorCode-License.txt`.

## Other third-party software

1. **[CodeSourceEditor](https://github.com/CodeEditApp/CodeEditSourceEditor) Copyright © 2022 CodeEdit. Licensed under the [MIT License](https://opensource.org/license/mit).**

2. **[SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) Copyright © 2019-2026 Miguel de Icaza (https://github.com/migueldeicaza), © 2017-2019 The xterm.js authors (https://github.com/xtermjs/xterm.js), © 2014-2016 SourceLair Private Company (https://www.sourcelair.com), and © 2012-2013 Christopher Jeffrey (https://github.com/chjj/). Licensed under the [MIT License](https://opensource.org/license/mit).**

3. **[SwiftGitX](https://github.com/ibrahimcetin/SwiftGitX) Copyright © 2024 İbrahim Çetin. Licensed under the [MIT License](https://opensource.org/license/mit).**

4. **[SwiftMarkdownEngine](https://github.com/nodes-app/swift-markdown-engine) Copyright © 2026 Luca Chen. Licensed under the [Apache License v2.0](https://www.apache.org/licenses/LICENSE-2.0). TypeNBash ships a modified copy of 0.15.0: `MarkdownStyler+Tables.swift` was changed so tables fill the available width and links in cells render as links.**

5. **[highlight.js](https://github.com/highlightjs/highlight.js) Copyright © 2006-2025 Josh Goebel and Other Contributors. Licensed under the [BSD 3-Clause License](https://opensource.org/license/bsd-3-clause). Bundled with the rendered Markdown editor for code block highlighting.**

6. **[SwiftMath](https://github.com/mgriebling/SwiftMath) Copyright © 2023 Computer Inspirations. Licensed under the [MIT License](https://opensource.org/license/mit). Renders LaTeX in the rendered Markdown editor.**
