# AGENTS.md

- Prefer removing obsolete internal paths over keeping compatibility layers or fallbacks, unless needed to preserve persisted user settings across upgrades. Choose the simplest implementation that fully meets current requirements; avoid speculative abstractions, configuration, and indirection.
- Grow the system incrementally. Start with the smallest version that works end to end, then build new capabilities on top of a working product. Never trade a working product for unfinished complexity.
- Before non-trivial implementation decisions, use the GitHub CLI (gh) to search for established libraries, existing implementations, and community best practices. Prefer mature, well-maintained solutions when they reduce complexity or improve reliability.
- Test observable behavior and meaningful invariants. Exercise public entry points for changes that affect package consumers.
- Create atomic, semantically meaningful commits following the repository's Conventional Commits style.
- Fold fixes to unpushed commits into the original commit using `git absorb`, `git commit --amend`, or `git rebase`, rather than creating follow-up commits. Never rewrite published history without explicit permission.
