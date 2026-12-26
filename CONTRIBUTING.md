# Contributing to Mint

Thank you for helping with Mint. This guide covers how to report problems, how to make a change, and what happens when a pull request is merged.

Mint is a personal project of [@Flameborn](https://github.com/Flameborn), developed in the open. Contributions are welcome, but the maintainer decides what goes in, and features that do not fit the project's direction may be declined. For anything bigger than a small fix, please open an issue first so we can agree on the approach before you spend time on it.

## Reporting bugs and asking for features

- Search the [issues](https://github.com/Flameborn/mint/issues) first; add to an existing one rather than opening a duplicate.
- For a bug, say what you did, what you expected and what happened, plus your macOS version and Mint version (Mint, About Mint). For VoiceOver problems, quote what VoiceOver said and what you expected it to say.
- Security problems: do not open a public issue. Use "Report a vulnerability" on the repository's Security tab.

## Ground rules

These come from [CLAUDE.md](CLAUDE.md), which describes the architecture and every settled decision in detail. Please read the parts that touch your change.

- **VoiceOver accessibility is a hard requirement.** Every control needs a correct role, label and value; everything must work with the keyboard alone; nothing may be conveyed only by colour, icon or sound. Test your change with VoiceOver when it touches anything VoiceOver reads, and say in the pull request how you checked it.
- **No emojis, symbol glyphs or decorative Unicode** anywhere: UI text, VoiceOver strings, docs, comments and commit messages. Write plain words ("Cmd+Shift+F6", "Up", "->").
- **Never lose or misreport output.** Reading may skip a flood, but says how many lines it skipped. Changes to what is read need tests in MintReader, where possible against a real shell.
- **Everything is modular.** New commands go through the command registry, so they get a menu item, keys and a place in the key settings.
- **Output of programs is untrusted.** Nothing a program prints may run something, open something or read the clipboard without the user's action.
- **Ask when something is unclear.** Library choices, UX behaviour, defaults and naming are the maintainer's decision. Ask in the issue or the pull request rather than guessing.
- **Performance counts.** Output is parsed off the main thread; drawing touches only the lines that changed.

## Setting up

Requirements and setup are in the [README](README.md#requirements). In short:

```sh
git clone https://github.com/<you>/mint.git
cd mint
scripts/bootstrap.sh
xcodegen generate
xcodebuild -project Mint.xcodeproj -scheme Mint -configuration Debug -derivedDataPath build/DerivedData build
```

Mint must be signed with a stable identity (see [Code signing](README.md#code-signing)); put yours in `Config/Signing.local.xcconfig`, which is not committed.

## Making a change

1. Fork the repository and create a branch from `master` with a short descriptive name (`fix-settings-nesting`).
2. Keep one topic per pull request. Small, focused pull requests are reviewed and merged faster.
3. Follow the style of the code around you: Swift 6 with strict concurrency, AppKit for the terminal and windows, SwiftUI for settings. Comments explain why, in plain sentences.
4. Add or update tests:
   - Package tests use Swift Testing: `swift test --package-path Packages/<Package>`.
   - UI changes need UI tests, which run the accessibility audit through the `audit(app)` helper: `xcodebuild -project Mint.xcodeproj -scheme Mint -derivedDataPath build/DerivedData test`. Tests must never touch real user settings or leave files behind.
5. Update `progress.md` with what changed and any decision made, and `CLAUDE.md` where it describes the behaviour you changed.
6. **Do not edit `docs/changelog.md`.** Write the changelog entries in your pull request's description instead (see below). This avoids merge conflicts between pull requests.
7. Write commit messages as a short summary line in the imperative or descriptive form ("Fix duplicated switch labels for VoiceOver"), then a blank line and the details if needed.

If you use an AI coding assistant, point it at `CLAUDE.md`: it holds the project's rules and is kept up to date.

## Opening a pull request

Open the pull request against `master`. The template asks for:

- **What and why**, with "Fixes #12" when it closes an issue.
- **Changelog**: one line per change users will notice, starting with "- ", written for users rather than developers. Write "None" when nothing changes for users (tests, docs, refactoring). Example:

  ```markdown
  ## Changelog

  - Fixed: the exit status was read before the output.
  ```

- **How it was tested**, including VoiceOver.

A check named "Changelog" runs on every pull request. It fails while the description has no Changelog section, and when it passes its log shows the entries that will be added. Editing the description runs it again.

The template is only filled in when you open the pull request on GitHub's website. When you write the description yourself (`gh pr create --body`, or an AI coding assistant opening the pull request), copy the template's headings: the "## Changelog" section must be there, and it must be followed by another heading (such as "## How it was tested"), because everything up to the next heading counts as changelog entries.

## What happens when your pull request is merged

When a pull request is merged, the Changelog workflow (`.github/workflows/changelog.yml`) adds its entries to the "Unreleased" section of [docs/changelog.md](docs/changelog.md), each followed by a link to the pull request and your GitHub name:

```markdown
- Fixed: VoiceOver read each switch in Settings twice. ([#6](https://github.com/Flameborn/mint/pull/6), thanks to [@user](https://github.com/user))
```

At the next release those entries become the GitHub release notes, where you are mentioned and listed as a contributor. Your commits keep your name as their author.

## For the maintainer

- **Merging:** merge on GitHub with "Create a merge commit" (or squash for messy histories); both keep the contributor as author. The workflow then commits the changelog entry to `master` as github-actions, so run `git pull` before working locally again. `scripts/release.sh` stops when master and origin/master differ.
- **Pull requests that should not appear in the changelog:** add the label "no changelog", or write "None" in the Changelog section.
- **A weak or missing entry:** edit the pull request's description before merging; the workflow reads it at merge time. Without a Changelog section, the title is used.
- **Merging locally** (for example to resolve conflicts): merge with `git merge --no-ff`, and push. GitHub marks the pull request as merged when its commits reach `master`, and the workflow adds its entry as for a merge on GitHub.
- **When the workflow failed:** run `scripts/changelog-pr.py <number>`, check the result and commit it. The script skips pull requests already in the changelog.
- **Applying a contribution by hand** (rewriting or cherry-picking it): keep the contributor as the commit author, or add a `Co-authored-by: Name <email>` line to the commit message, and credit them in the changelog entry the same way the script does.

## License

Mint is released under the [MIT License](LICENSE). By contributing, you agree that your contributions are licensed under the same license.
