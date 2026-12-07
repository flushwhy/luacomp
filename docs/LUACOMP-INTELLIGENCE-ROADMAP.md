# LuaComp Intelligence: roadmap

LuaComp started with a simple goal: turn Lua into a native program. I want to take that further.

The long-term direction is a compiler that does more than translate Lua into LLVM IR and rely on a fixed set of hand-written decisions. I want LuaComp to understand more about the programs it compiles, learn which optimizations are useful, use real execution data, and eventually discover better optimization strategies.

The ML work is part of the compiler. It is not a separate demo bolted onto the side, and it is not about compiling machine-learning workloads. The research target is compiler intelligence.

This is an ambitious direction. It is also a roadmap, not a claim that these capabilities already exist. The current compiler must keep working while we build toward it.

## The direction

LuaComp should grow into three things that reinforce each other:

1. **A fast native Lua compiler.** It should produce useful native executables, preserve Lua behaviour, and compete seriously with existing Lua implementations on the workloads where native compilation helps.
2. **A native Lua implementation.** The compiler, runtime, libraries, and tooling should form a coherent implementation rather than a thin wrapper around another interpreter.
3. **A compiler research platform.** It should give us the infrastructure to collect evidence, train models, test optimization ideas, and reproduce results.

These are not three separate products. The compiler gives the research platform real programs and real constraints. The research work should improve the compiler. The native implementation gives us control over the runtime and the information available to optimizations.

The goal is not to put a neural network in every part of the build. The goal is to make better compiler decisions, prove that they are better, and keep the result practical.

## What I mean by a 2026 compiler

I want LuaComp to make use of modern compiler research without losing the things that make a compiler dependable.

That means:

- It can reason about source, types, control flow, generated IR, and runtime behaviour.
- It can estimate the likely benefit and cost of an optimization before spending time on it.
- It can learn from representative workloads instead of relying only on fixed thresholds.
- It can choose or order optimizations based on the program in front of it.
- It can use profile information to make better decisions across builds.
- It can explore strategies that were not manually written as individual special cases.
- It can explain why it made a decision and provide enough evidence to reproduce it.

ML should help decide *which valid optimization to try*. It must not get to redefine Lua semantics or silently remove the checks that keep a fast path correct.

## Where the compiler is today

The current implementation is a useful starting point:

- The frontend has a lexer, parser, resolver, and narrow local-number inference.
- The backend emits LLVM IR and uses clang/LLVM tooling to produce native executables.
- The C runtime provides Lua values, tables, closures, coroutines, libraries, and garbage collection.
- Some operations already use guarded fast paths, with the normal runtime path retained when the fast case does not apply.
- Literal tables can be baked into compact data.
- There is an opt-in profile path for guiding optional fast paths.
- The build cache avoids repeating work for unchanged inputs.
- There are correctness, stability, memory, sanitizer, and benchmark harnesses.
- The offline memory-risk advisor extracts deterministic features from emitted IR and ranks sites for review.

There are important limits too. The current type inference is deliberately narrow, and there is no real SSA layer yet. The memory advisor uses fixed, hand-written weights. It is not a trained ML model and it does not control compilation.

That distinction matters. We should build on what exists, but we should not describe a heuristic as machine learning or a partially implemented feature as finished.

## The research tracks

The tracks below can overlap. They are separated so that each has a clear research question and a way to measure progress.

### 1. Learned cost models

**Question:** Given a program region and a possible optimization, can a model predict whether the change is worth doing?

The model should eventually estimate more than one number:

- Runtime impact.
- Code-size impact.
- Register pressure and memory impact.
- Compilation-time overhead.
- Risk of making another part of the program slower.

Start with simple models. A linear model gives us a baseline we can understand. Tree-based models can capture interactions between features. Small neural models are worth testing once we have enough data. More complex models have to earn their place through better results.

The first useful experiment should target something LuaComp already does: guarded fast paths. Use profile hits and fallbacks, type information, operation shape, and basic IR features to estimate when a fast path is likely to pay off.

The model should report uncertainty as well as a prediction. A low-confidence prediction should not be treated like a strong one.

### 2. Learned optimization selection and ordering

**Question:** Can LuaComp learn which existing optimization to apply, and in what order, for a particular program?

Start with ranking a small set of existing, individually validated choices. Then test whether the order of passes matters and whether a model can choose a better sequence than a fixed pipeline.

Possible approaches include:

- Supervised ranking from measured optimization outcomes.
- Contextual bandits for choosing between known alternatives.
- Bayesian or evolutionary search over pass configurations.
- Reinforcement learning for longer optimization sequences.

Do not jump straight to a large RL system. First establish that the compiler can measure candidate outcomes reliably and that the simpler baselines are not already good enough.

### 3. Program representations and embeddings

**Question:** What is the most useful representation of a Lua program for learning compiler decisions?

The feature set can grow in stages:

1. Counts and properties from the AST and inferred types.
2. LLVM IR instruction and block features.
3. Control-flow graph and data-flow features.
4. Function-level and module-level representations.
5. Learned embeddings and graph models.

A graph model may be a better fit than a large transformer for compiler structure. We should test that rather than assume it. Keep representations interpretable where possible, and make sure the model sees enough context to understand the decision it is being asked to make.

### 4. Runtime-guided learning

**Question:** Can execution profiles help the compiler make better decisions on later builds?

Lua is dynamic. Static information alone will not always tell us what a table contains, which branches are hot, or how a function is actually used.

Useful signals include:

- Function and loop hotness.
- Type distributions at important operations.
- Branch frequencies.
- Table access patterns.
- Allocation rates and garbage-collection pressure.
- Fast-path hits and fallback rates.

Start with offline profiles. Keep profile files versioned and tied to the source and compiler that produced them. Later, investigate profile-conditioned specialization and learning across repeated runs.

This does not require a JIT. The first version can remain an ahead-of-time compiler that uses information collected from representative executions.

### 5. Optimization discovery

**Question:** Can the system find useful transformations or combinations that we did not write by hand?

This is where the research gets more experimental:

- Search over validated pass sequences.
- Discover better lower-level implementations of common operations.
- Explore peephole rewrites and instruction selection.
- Use evolutionary search or RL to propose candidates.
- Investigate superoptimization for small, bounded regions.

Every candidate must pass semantic and correctness checks before performance matters. A faster wrong program is not an optimization.

The compiler should keep a record of the candidate, the inputs it was tested against, the correctness result, the benchmark environment, and the measured outcome. A discovered strategy should not become a default just because it won one synthetic benchmark.

### 6. Automated compiler research

**Question:** Can tooling help us find the next useful compiler experiment?

A research assistant could inspect benchmark regressions, identify repeated fallback patterns, group similar IR shapes, suggest hypotheses, and prepare candidate experiments.

An LLM can help explain results or suggest what to investigate. It should not have unrestricted authority to change production compiler behaviour. Suggestions need to become ordinary patches with tests, review, and reproducible evidence.

## The architecture

Keep training outside the normal compiler build.

The intended flow is:

```text
Lua source
   |
   v
Frontend and analysis
   |
   v
Compiler observations ---- Runtime profiles
   |                            |
   +-------------+--------------+
                 |
                 v
          Feature extraction
                 |
        +--------+---------+
        |                  |
        v                  v
  Research pipeline   Native inference
  (training/search)   (validated model)
        |                  |
        v                  v
  Model artifacts ---> Intelligence layer
                           |
                           v
                 Existing optimization pipeline
                           |
                           v
                    LLVM IR and runtime
                           |
                           v
                   Correctness + benchmarks
                           |
                           +---- feedback
```

The research pipeline can use Python, PyTorch, scikit-learn, or other tools that make sense for an experiment. Normal compilation should not need Python, a GPU, a network connection, or a model download.

The compiler should consume a small, versioned model artifact through a narrow inference interface. The inference implementation can be selected after measuring the real options. A compact native implementation may be better than shipping a large runtime for a small model.

The intelligence layer should be replaceable. It should not spread model-specific code throughout the frontend, backend, or runtime.

## Correctness comes first

There are three levels of authority:

1. **Advisory:** the model reports a prediction or ranks opportunities. The compiler's current behaviour is unchanged.
2. **Controlled selection:** the model chooses between a limited set of existing, validated strategies.
3. **Experimental discovery:** a research tool proposes new transformations. These remain outside normal builds until validated and reviewed.

The model never gets to bypass semantic guards. It cannot decide that a Lua operation is safe merely because the prediction has high confidence.

Every model-driven decision needs:

- Validated inputs and a known feature schema.
- A known model version and digest.
- Bounded inference time and resource use.
- A valid decision from an explicit set of allowed choices.
- A deterministic fallback when the model is missing, invalid, uncertain, or fails.
- Correctness tests for the selected compiler path.
- Performance evidence against a baseline.

Confidence is not proof of correctness. Translation validation, differential testing, property testing, fuzzing, and sanitizers should be used wherever they fit the transformation.

If anything goes wrong, normal compilation must still have a safe path.

## Data and experiments

Models are only as good as the data behind them. We need reliable measurements before we need complicated models.

For each experiment, record as much of this as applies:

- Source digest and workload identity.
- Lua dialect and compiler revision.
- Compiler flags and optimization configuration.
- Frontend, type, IR, CFG, and data-flow features.
- Optimizations considered, selected, and applied.
- Profile information and runtime counters.
- Correctness result.
- Runtime, memory, allocation, and code-size measurements.
- Compilation time and inference overhead.
- CPU, operating system, LLVM/clang version, and relevant toolchain details.

Split training, validation, and test data by whole program or project, not random functions from the same project. Otherwise, nearly identical code can leak into both training and test sets and make the model look better than it is.

Keep experiment configurations and model artifacts versioned. A result should be reproducible from its inputs, compiler revision, model, and environment metadata.

## Benchmarks

The benchmark suite needs to represent the kinds of programs LuaComp is meant to run.

Include:

- Numeric loops and mathematical workloads.
- Algorithms and data structures.
- Tables, arrays, hashes, and metatables.
- Closures, calls, varargs, and multiple returns.
- Allocation-heavy workloads and garbage collection.
- CLI programs that read and write real data.
- LÖVE projects and larger multi-file Lua programs.

Compare against stock Lua 5.1 and 5.4 where applicable, LuaJIT where supported, and LuaComp with and without the relevant optimization or model.

Measure:

- Runtime, including repeated runs and variance.
- Memory and allocation behaviour.
- Executable and generated-code size.
- Compile time.
- Model inference overhead.
- Correctness and output equivalence.

Use warm-ups, repeated measurements, and a documented environment. Report individual workload results as well as an aggregate such as geometric-mean speedup. Do not let one benchmark hide regressions elsewhere.

The model must be compared against simple baselines: no optimization, the existing heuristic, and a straightforward hand-tuned policy. If ML cannot beat those reliably, it does not belong in that decision yet.

## The IR and analysis work

The current backend emits LLVM IR directly, and a real SSA layer is still unfinished. That is a significant piece of work for the longer-term research direction.

Build the internal representation incrementally. It should eventually support:

- Explicit values and definitions.
- Basic blocks and control-flow edges.
- SSA form and use/definition relationships.
- Dominance and loop information.
- Data-flow analysis.
- Alias and effect information.
- Source locations and links back to Lua constructs.

Do not block the first ML experiments on completing SSA. Existing LLVM IR plus metadata is enough to begin collecting useful features and training an initial cost model. The internal IR becomes more important as we move toward deeper transformations and program representations.

## Development phases

These are capability milestones, not calendar promises. We should move forward when the evidence and implementation are ready.

### Phase 0 — Establish the baseline

- Audit every current optimization decision and its guards.
- Document the current profile format and fast-path behaviour.
- Record benchmark baselines for supported workloads.
- Separate current heuristics from genuinely learned components.
- Define correctness and performance requirements for model-driven choices.

**Exit:** We know what the compiler does today and have repeatable measurements to compare against.

### Phase 1 — Observation and data collection

- Define versioned feature schemas.
- Extract AST, type, LLVM IR, and basic control-flow features.
- Connect profile counters to workload-level observations.
- Record compiler, runtime, platform, and toolchain metadata.
- Add a dataset collector and validation tools.
- Improve benchmark repeatability and reporting.

**Exit:** We can collect and validate useful observations from real programs without changing normal compilation.

### Phase 2 — First learned models

- Build a linear baseline and a tree-based baseline.
- Train a first model to predict the profitability of existing guarded fast paths.
- Compare model results with the current heuristic and simple baselines.
- Measure prediction quality, uncertainty, and inference cost.
- Export a versioned artifact and validate it independently of training.

**Exit:** We have a real trained model, a reproducible evaluation, and evidence about where it helps and where it does not.

### Phase 3 — ML-assisted compilation

- Add a narrow native inference interface.
- Start in advisory mode.
- Produce explainable recommendations and decision records.
- Add controlled selection between already validated alternatives.
- Keep deterministic fallback behaviour.
- Test model loading and inference on Windows/MSVC, Linux, and macOS.

**Exit:** A model can influence a limited compiler decision without making the compiler dependent on ML.

### Phase 4 — Stronger program understanding

- Design and implement the internal SSA representation.
- Add CFG, dominance, loop, and data-flow analysis.
- Expand features from individual operations to functions and modules.
- Experiment with embeddings and graph models.
- Evaluate whether richer representations actually improve decisions.

**Exit:** The compiler has stronger structural analysis, and richer models have earned their complexity.

### Phase 5 — Adaptive optimization

- Add profile-conditioned cost models.
- Learn to rank and order existing optimization passes.
- Explore contextual bandits and other bounded selection strategies.
- Investigate cross-run learning and profile-guided specialization.
- Measure compile-time overhead and stability.

**Exit:** LuaComp can select among validated strategies based on program and workload evidence.

### Phase 6 — Frontier experiments

- Build a compiler optimization environment for search and learning.
- Explore RL and evolutionary optimization.
- Investigate superoptimization and transformation discovery.
- Automate benchmark regression analysis and experiment generation.
- Keep experimental transformations isolated until validated.

**Exit:** We have reproducible research results and at least one discovered strategy that improves on the established baselines without sacrificing correctness.

### Phase 7 — Research compiler release

- Stabilize the feature and model interfaces.
- Publish reproducible benchmarks and experiment descriptions.
- Document supported models and their limitations.
- Make advisory and experimental modes explicit.
- Keep the standard compiler path useful without optional research components.

**Exit:** LuaComp is useful as a compiler and credible as a platform for compiler research.

## First implementation backlog

The first tasks should build the foundation rather than jump straight to RL.

| ID | Work | Priority |
| --- | --- | --- |
| LC-ML-001 | Audit current optimization decisions and guards | Critical |
| LC-ML-002 | Establish repeatable benchmark baselines | Critical |
| LC-ML-003 | Define compiler observation and feature interfaces | Critical |
| LC-ML-004 | Define versioned dataset and experiment schemas | Critical |
| LC-ML-005 | Build a dataset collector and validator | High |
| LC-ML-006 | Build a reproducible experiment runner | High |
| LC-ML-007 | Train and evaluate the first fast-path cost model | High |
| LC-ML-008 | Define a model artifact contract and validator | High |
| LC-ML-009 | Add a native inference interface in advisory mode | High |
| LC-ML-010 | Design the internal SSA representation | High |
| LC-ML-011 | Add CFG and data-flow feature extraction | Medium |
| LC-ML-012 | Evaluate program embeddings and graph models | Medium |
| LC-ML-013 | Prototype learned pass selection and ordering | Medium |
| LC-ML-014 | Add profile-conditioned optimization experiments | Medium |
| LC-ML-015 | Build a bounded optimization-search environment | Experimental |
| LC-ML-016 | Explore transformation discovery and superoptimization | Experimental |
| LC-ML-017 | Prototype automated compiler research assistance | Experimental |

## Repository direction

Keep the current layout working. Do not move half the compiler just to make the directory tree look like a research project.

As the work grows, the natural boundaries are:

- **Compiler observations:** features and metadata emitted by the compiler.
- **Intelligence:** artifact loading, inference, validation, and decision policies.
- **Research:** training, datasets, experiments, evaluation, and search environments.
- **Tests:** correctness, model validation, optimization regressions, and cross-platform inference.

The existing `tools/memory-advisor/` should remain its own offline review tool. Its extraction and artifact-validation patterns may be useful, but its fixed-weight ranking is not the compiler's learned optimization system.

Any new CI work should extend the existing pipeline. Keep Windows/MSVC, Linux, and macOS in the support matrix. Small deterministic checks belong on pull requests; longer benchmark and research runs can happen on main or on a schedule. A model or benchmark change must not silently weaken correctness coverage.

## What we should build first

The first sprint is straightforward:

1. Audit the current profile and guarded fast-path decisions.
2. Write down the feature data those decisions need.
3. Make the benchmark harness reliable enough to compare small changes.
4. Define the first observation and experiment schemas.
5. Collect data from existing workloads.
6. Train a simple baseline model for fast-path profitability.
7. Run it in advisory mode and compare it with the current heuristic.

No model should change emitted code in this first pass.

That gives us a real starting point: a working compiler, measured baselines, real workload data, and our first honest answer to whether learned compiler decisions can improve LuaComp.

## The rule I want to keep

**Make the compiler useful first, make it measurable, then make it learn.**

I want this to be ambitious research, but I do not want LuaComp to spend a year building ML infrastructure and forget that it is supposed to compile Lua. Every research step should connect back to a better compiler, a clearer understanding of compiler behaviour, or a result that someone else can reproduce.
