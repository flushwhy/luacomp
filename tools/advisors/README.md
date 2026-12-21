# Advisor model artifacts

`export_artifact.py` converts an offline `ridge_linear` model into the
zero-dependency JSON format `luacomp.advisor_model/v1`.

The artifact contains:

- `schema`: the version string above.
- `task`: `layout_packing` or `guard_outcome`.
- `model_type`: currently `linear`.
- `feature_names`: ordered feature names; `weights` uses this exact order.
- `weights` and `bias`: finite numeric linear-model parameters.
- `labels`: optional candidate labels the model is allowed to rank.
- `min_confidence`: minimum sigmoid(linear score) accepted by the caller.
- `sha256`: lowercase SHA-256 of canonical UTF-8 JSON for every other field.

Canonical JSON sorts object keys and uses compact separators. The digest does
not cover itself. `source_digest` is deliberately forbidden: model artifacts
are reusable across source files and workloads. Source/profile freshness stays
in the separate runtime profile/evidence formats.

For `guard_outcome`, the compiler currently supplies features in this exact
order: `hits`, `falls`, `candidate_keep`, `candidate_skip`. It always offers
`keep`; it offers `skip` only when the existing deterministic profile rule
already considers that option legal. `rank` and `strict` mode may choose among
those caller-supplied options, but invalid or low-confidence artifacts fall
back to the deterministic profile decision without failing compilation.

Example export:

```sh
python tools/advisors/export_artifact.py ridge-linear.json advisor-model.json
```
