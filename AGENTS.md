## Local build and scratch storage

On macOS run project builds, tests and simulator work through `scripts/local-build` from the checkout root. Use `scripts/local-build shell` for ad hoc Cargo, model tools, downloads and temporary exports. In that shell create jobs with `mktemp -d "${TMPDIR%/}/job.XXXXXX"`. Save desired results before clearing a job. If a volume is full or a sandbox write is denied, use `status` and inspect the managed directories. Preserve existing work and use the documented cleanup procedure. Raw `cargo`, `xcodebuild`, `simctl`, GUI Run/Test, `/tmp` and Downloads bypass project routing. The two 8 GiB limits are shared across worktrees. [Commands and scope](ios/README.md#diskplads-til-lokal-udvikling)

Always save required results, then remove this task's own completed temporary jobs and redundant test artifacts.
Use `scripts/local-build status` to check space and `scripts/local-build clean-coreml-cache` to clear any remaining idle simulator model cache. Preserve app data and other jobs.

<!-- OPENWIKI:START -->

## OpenWiki

This repository has a generated `openwiki/` evidence index. It is optional just-in-time context, not required startup reading.

- Do not enumerate, preload, or search wikis at task start. Use retrieval when the user asks for it, when unfamiliar architecture or dependency behavior materially affects the task, or when source inspection leaves an important uncertainty. Stop once the question is grounded.
- When those conditions apply and OpenWiki retrieval tools are available, use `openwiki_search` for just-in-time context and `openwiki_read` for the relevant complete sections. If search returns `workspace_required`, ask which listed workspace to use and retry with its ID.
- Use `openwiki_list_workspaces` or `openwiki_list_wikis` when workspace membership itself needs to be discovered.
- If the retrieval tools are unavailable, read `openwiki/quickstart.md` and follow its links to the relevant pages.
- Treat source code and tests as authoritative. A brief's unknowns and review items are verification gaps, not automatic requirements.
- Prefer the narrowest quiet validation that proves the changed behavior. Preserve complete failure output.

Use the repository's documented maintenance process to refresh generated pages after source changes. Check its configuration and completed runs before relying on automatic updates. Do not hand-edit generated OpenWiki pages unless explicitly asked; prefer updating source code/docs and letting OpenWiki regenerate.

<!-- OPENWIKI:END -->
