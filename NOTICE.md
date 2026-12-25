# Notices

Nestora is a native rewrite of Dirlume. Its rules, plan format, wording and behaviour come from Dirlume 2.0.0-b1, which is under the MIT License. Its notice, in full:

> MIT License
>
> Copyright (c) 2026 Dirlume contributors
>
> Permission is hereby granted, free of charge, to any person obtaining a copy
> of this software and associated documentation files (the "Software"), to deal
> in the Software without restriction, including without limitation the rights
> to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
> copies of the Software, and to permit persons to whom the Software is
> furnished to do so, subject to the following conditions:
>
> The above copyright notice and this permission notice shall be included in all
> copies or substantial portions of the Software.
>
> THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
> IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
> FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
> AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
> LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
> OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
> SOFTWARE.

## What is inside the app

Everything in the app is Nestora's own code under the same license. No third-party library, font, web graph library or model is bundled.

- Random numbers for clustering use the published MT19937 method (Makoto Matsumoto and Takuji Nishimura), written again in Swift so that results match Dirlume.
- System parts used from macOS, not bundled: SwiftUI, AppKit, PDFKit, Vision, ImageIO, Core Graphics, SQLite and zlib.

## Optional tools

These are never bundled, installed or downloaded by Nestora. If you have them, they keep their own licenses: Ollama, LM Studio, any other local model server, the models you put in them, and sb-para.

Names of other products belong to their owners.
