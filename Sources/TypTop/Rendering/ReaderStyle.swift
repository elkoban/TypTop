/// Default reading stylesheet (follows the system light/dark appearance).
enum ReaderStyle {
    static let css = """
    :root {
      color-scheme: light dark;
      --text: #1f2328; --muted: #59636e; --border: #d1d9e0; --code-bg: rgba(129,139,152,0.12);
      --link: #0969da; --quote: #59636e; --bg: #ffffff;
    }
    @media (prefers-color-scheme: dark) {
      :root {
        --text: #e6e6e6; --muted: #9198a1; --border: #3d444d; --code-bg: rgba(101,108,118,0.25);
        --link: #4493f8; --quote: #9198a1; --bg: #1e1e1e;
      }
    }
    html { background: var(--bg); }
    body {
      margin: 0; padding: 40px 48px 80px;
      font: 16px/1.65 -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif;
      color: var(--text); background: var(--bg);
      -webkit-font-smoothing: antialiased;
    }
    .markdown-body { max-width: 760px; margin: 0 auto; }
    h1, h2, h3, h4, h5, h6 { line-height: 1.25; margin: 1.6em 0 0.6em; font-weight: 600; }
    h1 { font-size: 2em; padding-bottom: .3em; border-bottom: 1px solid var(--border); }
    h2 { font-size: 1.5em; padding-bottom: .3em; border-bottom: 1px solid var(--border); }
    h3 { font-size: 1.25em; }
    h4 { font-size: 1em; }
    h5, h6 { font-size: .9em; color: var(--muted); }
    .markdown-body > :first-child { margin-top: 0; }
    p, ul, ol, blockquote, pre, table { margin: 0 0 1em; }
    a { color: var(--link); text-decoration: none; }
    a:hover { text-decoration: underline; }
    ul, ol { padding-left: 2em; }
    li + li { margin-top: .25em; }
    li > input[type=checkbox] { margin: 0 .4em 0 -1.3em; }
    blockquote { margin-left: 0; padding: 0 1em; color: var(--quote); border-left: .25em solid var(--border); }
    code, pre { font-family: ui-monospace, "SF Mono", Menlo, monospace; font-size: .875em; }
    code { background: var(--code-bg); padding: .15em .35em; border-radius: 5px; }
    pre { background: var(--code-bg); padding: 14px 16px; border-radius: 8px; overflow-x: auto; line-height: 1.45; }
    pre code { background: none; padding: 0; font-size: 1em; }
    hr { border: 0; height: 1px; background: var(--border); margin: 2em 0; }
    img { max-width: 100%; }
    table { border-collapse: collapse; display: block; overflow-x: auto; }
    th, td { border: 1px solid var(--border); padding: 6px 13px; }
    th { font-weight: 600; }
    tr:nth-child(2n) td { background: var(--code-bg); }
    """
}
