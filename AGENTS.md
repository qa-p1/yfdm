# Working on yfdm

yfdm is a download manager for Android, iPhone and iPad, Windows, Mac and Linux. This file is the rules for working on it. The [README](README.md) says what it does, how to build it and where things are.

## Before a push

```sh
flutter analyze --no-fatal-infos && flutter test
cargo test --manifest-path rust/Cargo.toml
(cd python && python -m unittest discover -s tests -p 'test_*.py')
(cd packages/yf_kit && dart run tool/kit.dart check && flutter test)
```

## Docs

Every README and document in yfdm, yfmp, yfme and yfph follows this.

- **No tables.** Not in Markdown, not in HTML, and none faked with aligned text or code blocks. Use a short list with a bold lead word, a sentence, or small sections with headings.
- **README order:** app icon 96 px wide with alt text; `# name`; one bold sentence and one or two plain ones; one line saying it is free and where it runs; screenshots that exist and are current; What it does; Get it; How it works; Privacy; sections only this app needs; Build it; Where things are; The yf series; Licence.
- **Documents:** one `#` title, then a line saying what the document is for. Sentence case headings. Short paragraphs. Relative links that work. The same names for the same things in all four apps.
- **Words:** plain and calm. No hype, no emojis, no em dashes. App names are lowercase (yfdm, yfmp, yfme, yfph), except in identifiers, file names and other literal values.
- **Changelog:** newest version first, `## <version>` headings, bullets.
