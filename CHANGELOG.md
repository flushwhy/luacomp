# Changelog

## [0.3.0](https://github.com/flushwhy/luacomp/compare/v0.2.2...v0.3.0) (2026-12-21)


### Features

* add full Zig releases and compiler doctor ([#29](https://github.com/flushwhy/luacomp/issues/29)) ([84401d2](https://github.com/flushwhy/luacomp/commit/84401d20f016b31c9b0bf5e3c4c58a8cb8ee3e3c))
* add layout packing ridge sweep harness ([829bbf1](https://github.com/flushwhy/luacomp/commit/829bbf1e1ec6a501a7b25d7c810b8c9e567b11aa))
* add powderline example and CI selftest ([#31](https://github.com/flushwhy/luacomp/issues/31)) ([5fd9005](https://github.com/flushwhy/luacomp/commit/5fd9005b6612393e5513649e432c90e2a210a0a9))
* add versioned advisor model artifacts ([#33](https://github.com/flushwhy/luacomp/issues/33)) ([97097e4](https://github.com/flushwhy/luacomp/commit/97097e4af79184bbde856ca89cea7c0140dbd581))
* complete LÖVE canvas and spatial audio ([#32](https://github.com/flushwhy/luacomp/issues/32)) ([1fd9d79](https://github.com/flushwhy/luacomp/commit/1fd9d79e8518654b1017f0d94db22b14ce51fb66))
* split core and LÖVE runtime packs ([#35](https://github.com/flushwhy/luacomp/issues/35)) ([168141f](https://github.com/flushwhy/luacomp/commit/168141f5bd74cc1f6b7c869c11331106c862e977))
* toolchain selection for zig cc (--cc, LUACOMP_CC) with bundled fallback ([#25](https://github.com/flushwhy/luacomp/issues/25)) ([3d38111](https://github.com/flushwhy/luacomp/commit/3d3811104ba499838ed355f4b9974bb6070e575d))


### Bug Fixes

* point Homebrew job to flushwhy/homebrew-tap and fix BSD-3-Clause license ([4b879d1](https://github.com/flushwhy/luacomp/commit/4b879d1fb595856f379ec52363eba6f68309b239))

## [0.2.2](https://github.com/flushwhy/luacomp/compare/v0.2.1...v0.2.2) (2026-12-19)


### Bug Fixes

* support --help in CLI and allow exit 2 in deb smoke test ([427d8cd](https://github.com/flushwhy/luacomp/commit/427d8cdd6566576769a74ac9dd682041c5636d7d))

## [0.2.1](https://github.com/flushwhy/luacomp/compare/v0.2.0...v0.2.1) (2026-12-19)


### Bug Fixes

* resolve absolute output path in package.sh ([c28939c](https://github.com/flushwhy/luacomp/commit/c28939cb14bcc1aaad48e5d64861d0119f392705))

## [0.2.0](https://github.com/flushwhy/luacomp/compare/v0.1.0...v0.2.0) (2026-12-19)


### Features

* add dynamic value runtime ([67d03aa](https://github.com/flushwhy/luacomp/commit/67d03aa89fee1ae7fe876d2ab07a93b6002abad5))
* add endless bullet hell example ([3d739f6](https://github.com/flushwhy/luacomp/commit/3d739f62344b86c8ed3a5d77191bef015076883c))
* add shop and turrets to bullet hell ([02f8cdb](https://github.com/flushwhy/luacomp/commit/02f8cdb2f8a20637189ef8ad7436a08336a11649))
* file IO with io.open and file handles ([#11](https://github.com/flushwhy/luacomp/issues/11)) ([315bf55](https://github.com/flushwhy/luacomp/commit/315bf55e657bbe64bb1cdb1eaa7586fbe19d573d))
* goto and labels with Lua visibility validation ([#15](https://github.com/flushwhy/luacomp/issues/15)) ([ccf8687](https://github.com/flushwhy/luacomp/commit/ccf868778e27aec9e38b42dc892f38b8413debab))
* infer numeric types for and/or and bitwise operations ([#16](https://github.com/flushwhy/luacomp/issues/16)) ([6a3d23d](https://github.com/flushwhy/luacomp/commit/6a3d23dc646f6e7ad09e57770de462194765034f))
* local-only research telemetry foundation ([#9](https://github.com/flushwhy/luacomp/issues/9)) ([c387a6e](https://github.com/flushwhy/luacomp/commit/c387a6ea2be1ff5990d1d50278be4b18a6e73ad3))
* LOVE MP3 decoding and 3D spatial audio ([#18](https://github.com/flushwhy/luacomp/issues/18)) ([d0dea4c](https://github.com/flushwhy/luacomp/commit/d0dea4cb59c78a2d25135b2e4fb702bd330a3dad))
* LOVE newCanvas with RGBA alpha retention ([#17](https://github.com/flushwhy/luacomp/issues/17)) ([5a38f4e](https://github.com/flushwhy/luacomp/commit/5a38f4e1ec6798a33e2df85e129bebfd9228f774))
* Lua stack tracebacks on errors and via debug.traceback ([#12](https://github.com/flushwhy/luacomp/issues/12)) ([27b16a3](https://github.com/flushwhy/luacomp/commit/27b16a35d43a603be7ba9a0099a94e0148062887))
* native plugin system with --plugin flag ([#8](https://github.com/flushwhy/luacomp/issues/8)) ([8fb677d](https://github.com/flushwhy/luacomp/commit/8fb677db0edc27384a3aacdb9ccdee392ce7879b))
* opt-in cross-compilation to Windows/Linux via zig cc ([#19](https://github.com/flushwhy/luacomp/issues/19)) ([dad3d49](https://github.com/flushwhy/luacomp/commit/dad3d49adb25bccbf7578660bd8ecc64745a19ea))
* polish last block survival ([73eecff](https://github.com/flushwhy/luacomp/commit/73eecff096282355bd35c1b1794290b332352541))
* restore bullet hell alongside starforge ([1bc319b](https://github.com/flushwhy/luacomp/commit/1bc319b8384cf5e2dbc9b7afa7001dd9c2785f28))
* rework bullet hell into starforge ([1fac829](https://github.com/flushwhy/luacomp/commit/1fac8290f6e7acc0bb008dffdf5bb7e91a1a91d9))
* standalone __gc finalizers on tables ([#14](https://github.com/flushwhy/luacomp/issues/14)) ([c285c13](https://github.com/flushwhy/luacomp/commit/c285c1341be5edaeba39dff4103bb1008a9554a4))
* turn bullethell into top-down survival ([55811ac](https://github.com/flushwhy/luacomp/commit/55811ac67c93c8a985fc16e55f109faaa5a09551))


### Bug Fixes

* close sanitizer leak and stack scan faults ([9e12559](https://github.com/flushwhy/luacomp/commit/9e12559c745ba639cc2e746054841d8c29a4adc4))
* ignore zero-byte Valgrind leak lines ([7bd7149](https://github.com/flushwhy/luacomp/commit/7bd71496cac53b3611ebe40726a5e457de49a403))
* mark shell scripts executable ([e67d302](https://github.com/flushwhy/luacomp/commit/e67d3027931192f973a2c042453efc519a659084))
* **pages:** deploy the static documentation site ([#7](https://github.com/flushwhy/luacomp/issues/7)) ([fe54ba6](https://github.com/flushwhy/luacomp/commit/fe54ba605441482826bd213ba227029faed60e27))
* preserve execute bit for cached executables ([5d0fea6](https://github.com/flushwhy/luacomp/commit/5d0fea68b93c89167a88a40acfefd91b58400c42))
* restore Windows and macOS CI builds ([6631938](https://github.com/flushwhy/luacomp/commit/66319386da92bce65f6c12aaf637086a2fcd2a75))
* stabilize nan output and example asset staging ([05de069](https://github.com/flushwhy/luacomp/commit/05de06916346ce76c3345a8ab663b8e97edf2dd2))
* stabilize numeric codegen and expand phase 1 compat coverage ([89882d8](https://github.com/flushwhy/luacomp/commit/89882d8c767839844b29875e925ac7b973c43064))
* stop large coroutine transfers overflowing the coroutine stack ([#13](https://github.com/flushwhy/luacomp/issues/13)) ([eb43735](https://github.com/flushwhy/luacomp/commit/eb437359eefedf02b6fa1eb8962c2b2e993f36db))


### Performance Improvements

* add fixed-arity value call entries ([5657e4b](https://github.com/flushwhy/luacomp/commit/5657e4b4c82ede03e59e3c9045e682e7ece825ee))
* dispatch dynamic calls through fixed-arity entries ([5a05813](https://github.com/flushwhy/luacomp/commit/5a05813f82a30cca7abee1cb49137d90c118cc7d))
* flatten single-result trailing calls ([78c84ec](https://github.com/flushwhy/luacomp/commit/78c84ec0eb83810cc895fd368534dafe8587a060))
* fuse plain field read-modify-write ([70288ef](https://github.com/flushwhy/luacomp/commit/70288ef5fa37e5404cbaa451e540df48affc9cf8))
* specialize ipairs loops with raw 5.1 iterator ([0f12ba6](https://github.com/flushwhy/luacomp/commit/0f12ba602b3a42851fe36bb1e199d12cf2a865e3))
* specialize plain table length expressions ([a9dc8e1](https://github.com/flushwhy/luacomp/commit/a9dc8e14b84f3c0b1beff69c59363a65c513818c))
