# Orca Custom

Personal Apple Silicon builds of [Orca](https://github.com/stablyai/orca). The base release and its official archive checksum are recorded in base.json. The Mac checks for stable releases every six hours. Each update brings forward the renderer changes with a three-way merge, keeping this branch's build recipe separate from upstream CI. A conflict stops publication. The installer waits until Orca exits.

- Independent linked chat tabs from [PR 78494](https://github.com/stablyai/orca/pull/78494), commit 1238104cb.
- Workspace grid based on [hyun-seung's PR 76832](https://github.com/stablyai/orca/pull/76832), commit 615531c77. Original authors retain their rights under the repository license.

The build verifies the vendor signature and ZIP digest, integrates the renderer, selects manual updates in the packaged desktop updater, then signs locally. It keeps the Orca profile identity. Do not run both builds against one profile at the same time. Back up the profile before changing versions. A profile opened by a newer build might need its matching backup when rolling back.
