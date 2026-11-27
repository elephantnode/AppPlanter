## AppPlanter

- Read `CLAUDE.md` before changing code. It covers the architecture, the build and test commands, and the safety rules that apply to every change.
- The only network call in the app is `UpdateChecker` hitting the GitHub releases API. Nothing else should phone home.
