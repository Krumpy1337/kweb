# kweb

Web browser engine for kOS, written in K.

## Features
- HTML parser with entity decoding (`&nbsp;`, `&amp;`, `&quot;`, `&lt;`, `&gt;`)
- 2x `<h1>` headings, styled `<h2>`/`<h3>`, `<p>` spacing, `<pre>`/`<code>` blocks, `<hr>`, `<blockquote>`
- Inline underlined clickable `<a>` links, `<form>`/`<input>` submission, and `<th>`/`<td>` table separators
- 128 KiB HTTP/1.0 client with `301`/`302` redirect following and FrogFind default search
- 8-entry Back/Forward history stack and proportional scrollbar

## Files
- `src/kweb.k`: HTML parser, layout, renderer, and browser UI
- `src/tcp_http.k`: minimal TCP/HTTP transport and redirect parser
