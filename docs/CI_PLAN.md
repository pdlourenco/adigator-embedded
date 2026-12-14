# CI plan for adigator-embedded (simplified V-model)

This plan defines the continuous-integration strategy for the repository.
It follows a simplified V-model: requirements are stated first (left leg),
each requirement is then assigned one or more tests that verify or validate
it (right leg), and the CI workflows execute those tests automatically.
Requirement/test IDs are stable so commits, issues, and test code can
reference them.

```
  Left leg (specification)                Right leg (test execution)

  REQ-T  Tool requirements   ──────────►  TS-S  System / validation tests
     │                                          ▲
  REQ-C  Component requirements ───────►  TS-I  Integration tests
     │                                          ▲
   (code: lib/, util/, embedding/) ────►  TS-U  Unit tests
```

Constraints that shape the plan (verified against the codebase):

- The code requires real MATLAB. The embedding layer uses `arguments`
  blocks (R2019b+), `readlines`/`writelines` (R2022a+), and string arrays,
  so **minimum release is R2022a**. **GNU Octave is not viable today**:
  besides those three features (all unsupported in Octave), the core relies
  on `classdef`-based operator overloading (`lib/@cada/cada.m`,
  `@cadastruct`) with heavy `subsref`/`subsasgn` dispatch, an area where
  Octave's classdef support is incomplete. Octave could only become an
  option after a deliberate compatibility layer (replace `arguments`
  blocks, shim `readlines`/`writelines`, audit string usage, verify classdef
  dispatch) — tracked as a possible future work item for license-free local
  runs and private-repo CI, not assumed by this plan. The cheap
  license-free alternative for contributors is the local pre-push script
  (§3.3), which runs the same suites in an existing MATLAB session.
- CI runs on GitHub Actions with `matlab-actions/setup-matlab@v2`.
  For a public repository, MathWorks provides licensed MATLAB on
  GitHub-hosted runners at no cost; for a private repository a MATLAB
  batch-licensing token must be stored as the `MLM_LICENSE_TOKEN` secret.
- MATLAB installation is the dominant fixed cost of every job, so the PR
  pipeline is a **single job** (one install, sequential steps) rather than
  parallel jobs that each pay the install (§3.1).
- The repository already contains validation assets that the test suites
  reuse rather than reinvent: the finite-difference harness in
  `tests/legacy/test_unarymath_rules.m`, and examples with built-in
  ADiGator-vs-finite-difference comparisons (`examples/jacobians/arrowhead`,
  `examples/jacobians/polydatafit`, `examples/stiffodes/brusselator`) —
  see §2.4a.
- Core transformation tests need base MATLAB only. The optimization
  examples need the Optimization Toolbox; code-generation validation needs
  MATLAB Coder. These are isolated in separate, individually skippable jobs.
- Known bugs documented in `docs/ANALYSIS.md` (B1-B22) must be *pinned* by
  tests. The `KnownIssue` tag + `assumeFail` mechanism (a test that detects the
  buggy behaviour and reports as filtered until the fix lands, then runs its
  trailing assertions as a regression guard) is the policy for *future* bugs.
  As of `docs/ANALYSIS.md` §1.5, **all of B1–B22 are fixed / mitigated /
  won't-fix / documented-limitation** — the open rough edges are the B19 `if`-guarded
  over-approximation residual (#108) and B40 (the vectorized refusal fence: one
  contraction escapes it, and none of its refusals carries an identifier), the
  latter held by the `IVectorizedFenceTest` self-healing tripwire (TS-I-31).
  Neither engages principle 1. The remaining `KnownIssue`-tagged tests are
  the self-healing B7–B10 cases in `IShapeMatrixTest`, which already run as
  guards (the tag removal is a verified-cleanup follow-up, not an open bug); the
  B17–B22 batch (§1.3c) is pinned by dedicated integration guards (TS-I-13..17).

---

## 1. Requirements (left leg)

### 1.1 Tool-level requirements (REQ-T)

| ID | Requirement | Acceptance criterion |
|----|-------------|----------------------|
| REQ-T-01 | **Derivative correctness.** Generated derivative files shall produce first and second derivatives — and, per R22, higher-order (`'nth-derivative'`) derivatives — that match a reference (analytic where available, central finite differences otherwise) for all supported operations. | Relative error ≤ 1e-6 (1st order) / 1e-4 (2nd order, FD reference) on all test points away from singularities; higher order checked against an analytic n-th derivative *(planned, R22)*. |
| REQ-T-02 | **Output conventions.** Wrapper outputs shall conform to `adigatorDerivativeConventions.m` / DESIGN §Contracts C-1: gradient of scalar f: Rⁿ→R is n×1; Jacobian of f: Rⁿ→Rᵐ is m×n; Hessian of scalar f is n×n; vector-function Hessian is [m·n × n] with row = (x₁−1)·m + y; **higher order (order k>2, C-1/ADR-0020)** the `[M·Nᵏ⁻¹ × N]` fold (row = i + (j₁−1)·M + … + (j_{k−1}−1)·M·Nᵏ⁻², col = j_k) *(planned, R22)*; generalized shapes per the conventions table. The output **form** (`matrix` vs `csc`/`*CSC`) and canonical **names** (C-6) are governed by REQ-T-11. | Asserted shape and element placement for every (input shape × output shape × density) combination; the order-k fold's shape + placement per stage, and the Decision-6 host utilities `dvp(D,V)` (contracts one derivative order — directional-derivative / Taylor-step reconstruction — permute-free for a single direction) and `unfold(D)` (lossless N-D view ↔ the flat fold) verified against the fold *(planned, R22)*. |
| REQ-T-03 | **Sparsity metadata consistency.** The exported per-role CSC pattern (`output.{Jacobian\|Gradient\|Hessian}CSC`, the sole sparse-pattern representation — [ADR-0030](decisions/ADR-0030-csc-sparse-pattern-contract.md), #192) shall be a superset of the numerically nonzero pattern and consistent with the wrapper's element placement, and shall satisfy the CSC invariants (monotone `ColPtr` with `ColPtr(1)==1`/`ColPtr(end)==Nnz+1`, strictly-increasing per-column `RowIdx`, unique in-range locations, empty-column pointers). | Superset + placement via `adigatorCSCToSparse` reconstruction equalling the matrix-mode derivative at random test points, plus the CSC invariant checks (TS-U-20/TS-I-25). |
| REQ-T-04 | **Embeddability.** With `embed_mode='l'` the tool-generated code shall introduce no `global` declarations and no runtime `load`; with `embed_mode='i'` additionally no `.mat` file and no `coder.load` (a *user's own* construct may pass through per ADR-0023 below). All three modes shall return numerically identical results. Per ADR-0021 (C-4), `'l'` is **deprecated** — it shall emit a one-time deprecation warning while remaining numerically identical — and the inline **`split_data`** two-file form shall hold the same invariants (both derivative and data files are source; no `global`/`load`/`.mat`/`coder.load`) *(planned, R24)*. Per ADR-0023 rev 2026-07-04 (C-4), a user's own cells / `load` / `global` in the differentiated source shall pass through **verbatim (as classic) with a `adigator:embed:unsupportedConstruct` warning** — embed is no more restrictive than classic; generation continues, the embed result is numerically identical to classic (B21 reclassified warn-and-allow; B22-in-embed cells generate), and constructs classic itself rejects still error from the core. | Static text checks on generated files + cross-mode numeric equality (exact, same arithmetic); the embed source-construct gate **warns and still generates** on a user's cells/`load`/`global` (construct emitted verbatim, embed-vs-classic AbsTol 0) while classic stays silent; split-form static + cross-mode checks and the `'l'` deprecation warning *(planned, R24)*. |
| REQ-T-05 | **Code-generation compatibility.** Files generated in modes 'l' and 'i' shall pass MATLAB Coder `codegen` (lib target) without errors and the MEX/lib shall reproduce MATLAB results. Where MATLAB Test is licensed (R2023a+), the equivalence check is performed via `matlabtest.coder.TestCase` (Build→Execute→`verifyExecutionMatchesMATLAB`), with the hand-rolled `codegen`+compare path retained as the Coder-only / floor-release fallback (ADR-0014). | `codegen` exit success; MEX output equals MATLAB output to 1e-12. License-gated — and **not verifiable on hosted CI**: Coder is unlicensed there, so every codegen test is *Filtered* inside a green job. **Verified by a LOCAL run only** (§3.2 "CI cannot verify codegen") — which is also why the #80a-2 embeddability gate (TS-S-09) is a local gate rather than a CI job. |
| REQ-T-06 | **Reproducibility.** Regeneration with identical inputs and options shall produce functionally identical files; `overwrite=0` shall refuse to clobber; user-specified `path` shall receive all generated artifacts and nothing shall be left in the calling directory. | Byte comparison modulo timestamps; file-location assertions. |
| REQ-T-07 | **Robustness / hygiene.** Invalid inputs and mid-transformation errors shall raise clean errors, restore the MATLAB path, close all file handles, leave no stray globals, **and leave the session able to perform a subsequent generation correctly**. *Re-entry is necessary, not implied:* releasing state is strictly weaker than being usable again — an engine can restore `path()`, close every handle and clear every global and still be unable to start over. This is an already-accepted consequence of [ADR-0011](decisions/ADR-0011-adigator-error-path-cleanup.md) ("safe to call in a loop / test campaign — a failed transformation cannot poison later ones") that had never been stated as a requirement, and REQ-T-09's Monte-Carlo campaign has always depended on it: `MCSmokeTest.negativeHygieneIsClean` runs nine malformed generations back-to-back in one process and its other campaigns share that process, so without re-entry every case after the first negative would be suspect. | `path()` before == after; open-file-handle delta empty (`openedFiles()`, falling back to `fopen('all')`); `who('global')` delta empty after failure injection; **a generation following an injected failure succeeds and matches its analytic reference**, sampled at BOTH failure modes — one dying in the initial user-function evaluation (before adigator's handles open) and one dying inside the transformation pass (with them open). |
| REQ-T-08 | **Example health.** All shipped examples shall run headless without error (toolbox-gated where applicable). | Each example `main.m` completes; spot numeric checks. |
| REQ-T-09 | **Randomized robustness (V&V).** Over a seeded Monte-Carlo campaign of generated derivatives (randomized function bodies, input/output shapes, sizes, densities, embed modes), outputs shall satisfy the tolerance-free oracles (cross-mode exact equality, known-derivative-by-construction, sparsity-superset) and the hygiene invariants of REQ-T-07. Where MATLAB Test + Coder are available (R2023a+), a *sampled* codegen-equivalence oracle additionally asserts that the compiled C of the embedded mode matches MATLAB over the random case (ADR-0014, cross-validating REQ-T-05 at scale). *Non-gating* — the campaign is opt-in/local; any failing seed shall be reproducible and reducible to a deterministic regression fixture. *(Phased build in `docs/ROADMAP.md` R9 / R14 / R15. Issue #38, ADR-0007, ADR-0014.)* | Pinned-seed smoke reports zero failures; each discovered failure is minimized (`mcShrink`) and promoted (`mcPromote`) into the deterministic suite. |
| REQ-T-10 | **Embedded-Coder (ERT) codegen completeness.** Every non-classic (`'l'`/`'i'`) generated derivative — gradient, Jacobian, Hessian, `gradient-reverse`, across `slim_embed` settings — shall codegen under the **stricter Embedded Coder target** — the single shared `adigatorCoderConfig()` (`coder.config('lib','ecoder',true)` **+ `EnableDynamicMemoryAllocation=false`**, so no `malloc` on the target), not only plain MATLAB Coder `lib` (which tolerates ERT-illegal struct-field patterns and was masking real embedded-codegen gaps). Every codegen site (`SCodegenTest`, `SRolledErtCodegenTest`, `oracleCodegenEquivalence`, `derivShowcaseC`, `loopboundPaddingPenalty`) consumes that one helper so the strict policy cannot drift across sites (issue #80). *(Core fork objective, issue #80; phased in `docs/ROADMAP.md` R20 — Gap A landed PR #81; Gap B rolled-path done via Path A (#89), with the unrolled form and reverse-mode deferred to R21. Distinct from REQ-T-05, which checks compiled-output equivalence; this checks ERT acceptance.)* | `ecoder` codegen exit-success for every (DerType × `'l'`/`'i'` mode × `slim_embed`) cell exercised by the showcase / campaign; no plain-`lib`-only pass left masking an ERT failure. **Exit-success is necessary, not sufficient:** a *bounded-but-large* derivative code-generates but is not embeddable — the worked instance being the **rolled Hessian** at 37.5 KB of stack for n=64, 63x hand-written, ERT-clean and green under every pre-ADR-0035 test (#217); `EnableDynamicMemoryAllocation=false` rejects only *unbounded* varsize, so the compiled `-fstack-usage` footprint (`measureErtFootprint`, R17c) is gated too - **not** by an invented byte ceiling but against the stack a **hand-written** derivative of the same maths needs (`generated <= K x hand-written` with **K per case** - 1.5x at parity, 4x where a bounded constant-factor gap is understood - ADR-0035, TS-S-09). A flatness rule was measured and rejected: even optimal hand-written `diag(exp(x))` grows. That is what makes "codegens" mean "embeddable" *(done, #80a-2)*. Rolled scalar-cost gradient/Hessian are green as of R20 Path A (#89, `SRolledErtCodegenTest` / TS-S-06); the still-open cells are the **unrolled** form and **reverse-mode** (deferred to R21), plus R20's remaining CI switch — **(b) done (#92: `SCodegenTest` + `derivShowcaseC` lib builds now `ecoder`)**, **(c) spec'd born-ERT** (ADR-0014 amended, #80 R20c — the campaign oracle's build targets `ecoder`; the oracle implementation is R15/maintainer-authored), (d) option-C printer suppression. Note the **unrolled** cell is open at the *acceptance* stage, not the footprint one: it does **not** ERT-codegen at all — nor under plain `lib` — so its once-quoted O(n²) stack figure cannot be reproduced (#216). License-gated — and **not verifiable on hosted CI**: Embedded Coder is unlicensed there, so every ERT cell is *Filtered* inside a green job. **Verified by a LOCAL run only** (§3.2 "CI cannot verify codegen"). |
| REQ-T-11 | **Generalized derivative output form.** Per ADR-0022 (C-6 output-form facet + C-2), respelled to CSC by [ADR-0030](decisions/ADR-0030-csc-sparse-pattern-contract.md) (#192), the output form shall be selectable via `der_output ∈ {matrix, csc}` selecting the generator's **top-order output** (a Hessian file's `Grd` companion is unaffected — decision b); each supporting DerType shall export its constant pattern once as per-role `*CSC` metadata (`output.{Jacobian\|Gradient\|Hessian}CSC`), and `csc` mode shall return the `Nnz×1` value vector in CSC order reconstructing the dense derivative exactly. The pre-release `'nonzeros'` form, the `jac_output` alias, and the `*Locs`/`*Structure` fields are **removed** (v2.0). Every wrapper's outputs shall use the canonical C-6 **names** — including the forward gradient returning `Grd` (not `Jac`). The full `(der_output × DerType × mode)` matrix and genuine per-derivative-level selection are **deferred to R25 phase 2**. *(Issues #84/#192; prerequisite for R22/#85.)* | `der_output='csc'` + `*CSC` reconstruction (`adigatorCSCToSparse`) equals the dense derivative to FD tolerance; `der_output='csc'` flips only the top output (a Hessian file's `Grd` stays dense); the removed `jac_output`/`'nonzeros'` spellings error; the forward-gradient signature asserts `[Grd, Fun]` — verified by TS-I-12/TS-I-25. Phase-2 support-matrix cells *(planned, R25 phase 2)*. |

### 1.2 Component-level requirements (REQ-C)

| ID | Component | Requirement |
|----|-----------|-------------|
| REQ-C-01 | `lib/@cada/cadaunarymath.m` | Every unary derivative rule shall match finite differences over each function's domain, including negative arguments and degree-mode variants. |
| REQ-C-02 | `lib/@cada/cadabinaryarraymath.m` | Every binary rule (incl. `atan2`, `power`, scalar-array broadcasting) shall match finite differences. |
| REQ-C-03 | Structural ops (`subsref`, `subsasgn`, `horzcat`, `vertcat`, `reshape`, `repmat`, `sum`, `transpose`, `mtimes`, `mldivide`) | Derivative values and `nzlocs` sparsity shall be correct for scalar/row/column/matrix operands. |
| REQ-C-04 | `util/adigatorGenJacFile.m`, `util/adigatorGenHesFile.m` | Dimension handling shall be correct in **every** branch: dense (`reshape`), scalar-of-vector, vector-of-scalar, scalar-of-matrix (remap), matrix-of-scalar (remap), matrix Jacobian sparse and full branches, vector-output Hessian (m≠n), gradient vs. Jacobian convention selection. *(Pins bugs B7, B8, B9, B10 of ANALYSIS.md.)* |
| REQ-C-05 | `embedding/adigatorPruneMat.m`, `embedding/adigatorReferencedIndex.m` | Pruning shall retain every `Index*` the (possibly slimmed) generated code still references and all non-empty `Data*` fields; with no slice it retains **all** `Index*` (the default). The slice-before-prune data shrink (issue #21 / ADR-0010) may drop an `Index*` only when a static scan proves the slimmed code cannot reference it (keep-all on any doubt). Integer down-casting shall apply **only** to `Index*` fields; `Data*` values shall remain `double` and bit-identical. *(Pins bug B1.)* |
| REQ-C-06 | `embedding/adigatorStructureToEmbedMfile.m` | Emitted data function shall round-trip: evaluating it returns a struct equal (values, classes, sizes, field set) to the input struct; emitted file shall be parseable (`checkcode` clean of errors). *(Pins bug B2.)* |
| REQ-C-07 | `embedding/adigator_patch_derivative.m` | Patching shall: remove the loader subfunction and loader guard, insert exactly one `%#codegen` per function, replace `global` per mode, wrap Gator data reads in `coder.const`, and behave correctly when patterns match multiple lines. *(Pins bugs B3, B4.)* |
| REQ-C-08 | Option handling (`adigatorOptions` + parsers in `util/`, `embedding/`) | Documented option spellings (upper/lower case) shall be accepted; unknown `embed_mode` values shall produce a clear error, including multi-character strings. *(Pins bugs B11, B12.)* |
| REQ-C-09 | File/path hygiene in generators | All opened file IDs shall be closed before generators return; `path()` restored on success and failure. *(Pins bug B13.)* |
| REQ-C-10 | Code quality | No new `checkcode` errors in `lib/`, `util/`, `embedding/`; warnings budget not exceeded (ratchet). |
| REQ-C-11 | Test-suite path isolation (`tests/AdigatorTestCase.m`, `tests/ci_prepush.m`) | Test classes that exercise `lib/`/`util/`/`embedding/` functions shall obtain the repo paths from the shared `AdigatorTestCase` base (or an equivalent `TestClassSetup` `PathFixture`), so the suite runs identically on a **clean path** (as CI and the pre-push hook do) and cannot pass only on a dirty interactive path. *(ADR-0017; issue #82 — the trap that reddened PR #81's CI twice.)* |
| REQ-C-12 | Path namespace (the folders `startupadigator.m` adds) | Every function file in a folder `startupadigator` puts on the MATLAB path, and the name of every class (`@…`) or package (`+…`) folder there, shall carry an `adigator` or `cada` prefix, so it neither shadows another toolbox's function nor is shadowed by one. The contents of class and package folders are exempt; apart from them, `startupadigator` and `Contents` are the only exceptions. *(Issue #271: another toolbox's `updatestruct` shadowed ours and broke Hessian generation.)* |
| REQ-C-13 | Struct merge (`embedding/adigatorUpdateStruct.m`) | Merging a field into a default struct shall cast the value to the default field's class and warn (`adigator:embed:typeCoercion`) exactly when the cast changes the value, `NaN`-aware: a `NaN` that survives the cast does not warn, a cast that loses the value does. *(Issue #271.)* |

---

## 2. Tests (right leg) and traceability

### 2.1 Unit tests — `tests/unit` (TS-U)

Fast, base-MATLAB only, no file generation beyond `tempdir`. Run on every
push and pull request.

| ID | Test | Verifies |
|----|------|----------|
| TS-U-01 | `URulesUnaryTest` — port of `tests/legacy/test_unarymath_rules.m` to `matlab.unittest`, FD sweep per rule with singularity exclusion. | REQ-C-01 |
| TS-U-02 | `URulesBinaryTest` — FD check of each binary derivative rule (plus, minus, times/`.*`, rdivide/`./`, power/`.^` with an inactive exponent, mtimes/`*`) with the variable of differentiation against constants of varied shapes (scalar/column variable × scalar/column/matrix constant) and against itself; `mod`/`rem` under every activity pattern × {scalar, vector} divisor at a fixed point away from the floor/fix steps, plus the zero-scalar-divisor guard (B41/B42); the raw generated-file derivative reconstructed from the C-2 fields and compared to a dense FD Jacobian. | REQ-C-02 |
| TS-U-03 | `UStructuralOpsTest` — small fixed functions exercising each structural op (concatenation, gather with duplicate indices, indexed-assignment scatter, transpose, reshape, sum, mtimes); reconstruct the unrolled derivative from `y.dX`/`y.dX_location`/`y.dX_size` (asserting the C-2 interface shape) and compare against dense FD Jacobians. | REQ-C-03 |
| TS-U-04 | `UPruneMatTest` — synthetic Gator structs (Index*, integer-valued Data*, sparse, empty fields) → prune → assert retained fields, classes (`Data*` stays double), values. B1 fixed → hard-assertion guard (`dataFieldsStayDouble`); no longer tagged. Plus the `referenced*` cases (issue #21, ADR-0010): the optional referenced-map drops the unread `Index*`, keeps a referenced (even empty) one, the unshrunk-table fallback, drops a wholly-unreferenced table, leaves `Data*` alone, and `emptyMap == 2-arg` keep-all. | REQ-C-05 |
| TS-U-05 | `UEmbedMfileTest` — property-style round-trip of randomized structs (doubles, logicals, chars, cells, n-d arrays, empties, complex) through `adigatorStructureToEmbedMfile`; `isequaln` + class checks; `checkcode` on emitted file. | REQ-C-06 |
| TS-U-06 | `UPatchTest` — golden-file tests: checked-in fixture inputs (representative generated files, incl. one with two loader guards and nested subfunction names) → patch → compare to checked-in expected outputs for modes 'l' and 'i'. B3/B4 fixed → hard-assertion guard; no longer tagged. | REQ-C-07 |
| TS-U-07 | `UOptionsTest` — option spelling/validation matrix. B11/B12 fixed → hard-assertion guard; no longer tagged. | REQ-C-08 |
| TS-U-08 | `UCoreErrorHygieneTest` (gated, `tests/unit`): a successful transform AND a malformed one (injected failure) must each leave `path()`, the open-file set, and `who('global')` unchanged; **and a generation that follows a failed one must still succeed and be numerically correct** — re-entry, checked against the analytic gradient, since released state is a weaker claim than a usable engine. Sampled at BOTH failure modes: `generationSucceedsAfterAFailedGeneration` injects an undefined-variable fixture, which dies in the initial test evaluation (the `eval(TestEvalStr)` in `adigator.m`) BEFORE `Tfid`/`Dfid` open, and `generationSucceedsAfterAFailureWithHandlesOpen` injects an unoverloaded operation (`sort`, B40), which passes that evaluation and dies inside the transformation pass (the empty trace run's call to `adigatortempfunc1`) with both handles open — the only mode that can reach a closed-print-FID hazard, and the one every other injection in the repo misses. Also pinned in the extended suite by the Monte-Carlo `mcGenNegative` / `oracleHygiene` pair (`MCSmokeTest.{negativeHygieneIsClean,successLeavesNoOpenHandles}`). Pins the B16 `adigator.m` error-path cleanup (ADR-0011); B13 family now pinned. `initialEvalFailureWarnsUnderAdigatorId` pins the id of the warning a failed initial test evaluation raises, `adigator:core:initialEvalFail` (#272). Per-call temp dir (#274): `eachCallUsesItsOwnTempDirOutsideTheInstall` reads the temp dir off the failing `adigatortempfunc1` stack frame of the `sort` fixture, run twice, and requires two different dirs, neither inside the installation, each removed once its failed call has unwound; `callLeavesTheInstallTempDirAlone` puts a file in `<install>/adigatorTempDir`, standing in for another process working there, and requires a generation to leave it in place; `subfunctionScratchFilesStayOutOfTheWorkingFolder` puts `adigatortempsubfunc2..4.m` in the working folder and requires an unrolled generation of a function with a subfunction to leave them unchanged, while checking that a generated file defines the subfunction's unrolled derivative (so the scratch-file path ran) and that the gradient is right. Before #274 every call deleted that one shared folder on entry and on exit, and an unrolled call on a function with subfunctions wrote and deleted its subfunction scratch files in the current folder. | REQ-C-09, REQ-T-07 |
| TS-U-09 | `ULintTest` — `checkcode` over `lib/`, `util/`, `embedding/` with error-level gating and warning ratchet file. | REQ-C-10 |
| TS-U-10 | `UForwardTapeTest` — `adigatorForwardTapeSlice` (the statement parser / backward value-tape slicer extracted from `adigatorGenRevGradFile` for reuse by the R7b field-slice, issue #21): parsing, dependency extraction, the backward slice (dead-statement removal, derivative-chain exclusion, scatter reads-old), and the rolled-control-flow / parse guards, on hand-written tape snippets. | R7b foundation (issue #21) |
| TS-U-11 | `UFieldSliceTest` — `adigatorFieldSlice` (and the shared `adigatorParseTape`), the field-granular backward slicer at the core of R7b (issue #21): dropping UNdemanded sibling fields of an output struct (`.dy_location`/`.dy_size`) and the constant index tables they reference while keeping demanded fields and their value chains; whole-vs-field demand, value-only demand, scatter, and the inherited control-flow guard. | R7b core (issue #21) |
| TS-U-12 | `USlimEngineTest` — the R7b slice engine (issue #21): `adigatorWrapperDemand` (which output-struct fields the wrapper reads, embed vs classic) and `adigatorSlimDerivBody` (locate body → field-slice → eval-free dependency-closure gate → re-emit), including the conservative bail-outs (no demanded fields, missing markers, line continuation, rolled control flow) and the no-op-when-all-demanded path. Text-in / text-out on hand-written generated-file snippets. | R7b engine (issue #21) |
| TS-U-13 | `UPeepholeTest` — the R7c union-copy peephole (issue #21; ANALYSIS §2.3(6)): `adigatorPeepholeUnionCopy` collapsing `v = zeros(K,1); v(idx)=src;` to `v = reshape(src,K,1);` only when `idx` resolves (Gator-index or literal range) to the ordered identity `1:K`; the ordered-vs-permuted and partial-fill distinctions, the self-reference / vectorized-form skips, and the bail-outs. | R7c core (issue #21) |
| TS-U-14 | `UParseBlockTest` — the opt-in rolled-`for…end`-as-a-unit parsing in `adigatorParseTape` (roadmap R7b/#44): a rolled loop collapses into one atomic `.block` statement whose `.writes` is the union of bases it assigns and whose `.deps` are the externally defined bases it reads (loop variables and loop-local temporaries excluded; loop-carried bases also initialised outside kept); the line span, nested control-flow swallowing, and that strict mode (the default) and top-level non-`for` control flow stay rejected. | #44 (R7b rolled-loop coverage) |
| TS-U-15 | `USlimDerivFileTest` — the interprocedural field-slice `adigatorSlimDerivFile` (issue #44 item 1; ADR-0009): splitting a multi-subfunction generated `_ADiGator*` file into per-function blocks, the forward worklist that propagates a callee's demand from the result-struct fields the caller reads at a kept call site, the per-function closure-gated slice and whole-file reassembly (dead value chains / unread output fields dropped in every function), single-derivative-function delegation to `adigatorSlimDerivBody`, the **block-aware** call-site / result-field scans that slice a rolled `for…end` in a multi-subfunction file (R10(a): a subfunction call or callee-result read nested in a kept loop is seen and its demand propagated — both the call-in-loop and read-in-loop cases), and the conservative whole-file bails (no demanded fields; an in-loop call whose result is not a plain whole-struct assignment). Text-in / text-out on hand-written snippets. | #44 item 1 (ADR-0009) |
| TS-U-16 | `UTestPathHygieneTest` (subclasses `AdigatorTestCase`) — meta-test guard (ADR-0017, issue #82): scans every `tests/{unit,integration}` class and reports by name any that has **neither** a base class **nor** a `TestClassSetup`, i.e. relies on a globally-`genpath`'d (dirty) path. Catches in the suite itself — so CI and the clean-path pre-push hook both flag it — the PR #81 failure mode (a new class calling `embedding/`/`util/` without a `PathFixture` passes on a dirty interactive path, errors on CI's clean path). Checks setup *presence*, not path correctness (the clean-path run catches that). **Note (2026-08-03):** this guard was itself silently absent from the gate for as long as the steps used `matlab-actions/run-tests` — as an `AdigatorTestCase` subclass it could not resolve its base class and was dropped from the suite without failing. Fixed by §3.1's `ci_gate`, and the generalisation of that lesson is `ci_suiteGuard`. | REQ-C-11 |
| TS-U-17 | `UNormTest` — the `@cada/norm` overload + `isnan`/`isinf`/`isfinite` predicates (issue #28): vector p-norm gradients (2/1/Inf/`fro`, row + column) vs FD, the induced/matrix norms raise `adigator:norm:matrixNorm` rather than mis-differentiating, and the predicates are derivative-free. | REQ-C-01 |
| TS-U-18 | `UStripDeadOutputIndicesTest` — the output-index-metadata strip (#80/#81, approach D): the `_size`/`_location` output-field index tables are removed from the embeddable-mode generated data while retained tables/values are unchanged. | REQ-T-04 |
| TS-U-19 | `ULoopboundGuardTest` — lockstep pin for the shared loopbound guard shape (`util/adigatorLoopboundGuard`, #181): what the emitter template prints, the recognizer regex matches with `{name, bound}` tokens (consumers: `adigatorForInitialize` emit, `adigatorPrintTempFiles` drop/rediff, `adigatorParseTape` slim keep-always); user-assert lookalikes (non-numeric bound, wrong operator, missing semicolon) must NOT match — they take the fail-loud `adigator:loopbound:rediff` path. util/-only path fixture by design. | REQ-T-02 (loopbound) |
| TS-U-20 | `UBuildCSCTest` — the `adigatorBuildCSC` canonicalizer (`util/adigatorBuildCSC`, #192/ADR-0030, R31 Phase A): CSC invariants (monotone `ColPtr`, `ColPtr(1)==1`, `ColPtr(end)==Nnz+1`, strictly-increasing per-column `RowIdx`, in-range/unique locations, empty columns as adjacent equal pointers), identity-permutation detection on natively-ordered input, non-identity constant-gather permutation correctness, duplicate/out-of-range rejection, uint32 range-guard fallback, and the host helpers (`adigatorCSCToLocs`/`adigatorCSCToSparse`) round-tripping. util/-only path fixture by design. | REQ-T-03 |
| TS-U-21 | `UGenerationStampTest` (`tests/unit`) — the provenance stamp every generated file carries (issue #200): same version+options+sources give the same id; a changed source, option or tool version moves it; **line endings and trailing whitespace do NOT** (post-#212 the tree is LF, but a checkout or editor can still hand CRLF, and the id must not move for a reason invisible in the file); the id is **independent of absolute path and of closure order** (hashing paths would make it machine-specific, and `mydepfun` does not promise a stable order — either would break the id's only job, telling a maintainer whether a committed derivative still matches its source); an unreadable source degrades rather than throwing, since provenance must never be why a differentiation fails; the timestamp is ISO 8601 UTC. Also pins the header's agreed content and, specifically, that it does **not** route users to the upstream maintainer's email or the sourceforge forums — the defect #200 opened with. License-free. | REQ-T-06 (partial: stamp determinism, **not** generated-file byte-reproducibility — since #200 generated wrappers and derivative files carry a wall-clock line, so they reproduce only modulo timestamps, which is what TS-I-03 compares. The embedded data functions keep the stricter #21 byte-identity) |
| TS-U-22 | `UGateArmedNoticeTest` (`tests/unit`) — the unarmed-pre-push-gate notice (#82, #245): silent when `core.hooksPath` is armed and on CI (a notice on every runner lint run is noise that teaches people to skim `ci_lint` output), printed with its one-line fix when unarmed, and **not** fooled by a lookalike path such as `.githooks-disabled` — a substring match would read that as armed and go quiet about a hook that never runs, which is the exact failure the notice exists to make visible. Advisory output, but a documented failure direction, which `REVIEW_CONTEXT.md` §Red flags requires be asserted rather than described. License-free. | REQ-C-11 (the local gate reproduces CI — an unarmed gate reproduces nothing) |
| TS-U-23 | `UUpdateStructTest` (`tests/unit`) — `embedding/adigatorUpdateStruct`'s type-coercion warning (#271): a `NaN` merged into a double field does **not** warn (the cast changed nothing; `isequal` called it changed because `NaN ~= NaN`), while the two lossy casts still do — `NaN` into `int32` (becomes 0) and `1.5` into `int32` (becomes 2). Both directions are pinned, so silencing the warning outright fails. License-free. | REQ-C-13 |
| TS-U-24 | `UPathNamingTest` (`tests/unit`) — the path namespace rule (#271): every `.m`/`.mlx`/`.p`/MEX file in the folders `startupadigator.m` adds starts with `adigator` or `cada`, except `startupadigator` and `Contents`. The names of class (`@*`) and package (`+*`) folders there are checked too; the methods inside them are not. The folder list is parsed from `startupadigator.m` itself, so a folder added there is scanned automatically; a second method pins that parse to the current five folders, so it then fails by name until its expected list is updated, and a respelled `addpath` cannot silently narrow the scan. License-free. | REQ-C-12 |
| TS-U-25 | `UInterp2ppTest` (`tests/unit`) — `adigatorGenInterp2pp`'s input-check identifiers (#271/#272): its copy of MATLAB's spline data checker raised under MathWorks' `MATLAB:chckxy:*`; repeated data sites under `'spline'` must now raise `adigator:interp2pp:RepeatedSites`. One id pins the family (the ten raise sites were renamed together; the checker is a local function, reachable only through the public entry point). License-free. | REQ-T-07 (clean errors on invalid input) |

### 2.2 Integration tests — `tests/integration` (TS-I)

Generate derivative files into `tempdir` via the real pipeline, evaluate,
and compare. Run on every pull request (slower, still base MATLAB).

| ID | Test | Verifies |
|----|------|----------|
| TS-I-01 | `IShapeMatrixTest` — the central dimension test. Hand-written cases (not `TestParameter`-parameterized) spanning input shape {1×1, n×1, 1×n, n×m} × output shape {1×1, m×1, 1×m, r×c} × density {dense, structurally sparse} × derivative {jacobian, gradient, hessian}. Asserts (a) output shape per the conventions table, (b) every element against dense FD, and (c) on the matrix Jacobian/Hessian cases, that the exported per-role `*CSC` metadata has the derivative's size (`.Size`) and reconstructs (via `adigatorCSCToSparse`) to a **sparsity superset** satisfying the CSC invariants — the B23 class (complemented by the specific B23 guard in TS-I-12). The B7/B8/B9/B10 cases are `KnownIssue`-tagged and self-healing (detect the buggy outcome → `assumeFail`; otherwise run the trailing assertions as guards); B7–B10 are now fixed (`ANALYSIS.md` §1.5), so they run as guards. **Caveat until the tag is removed:** a *re-introduced* B7–B10 regression would re-trigger the `assumeFail` and report as *filtered*, not *failed* — so these are weaker than a true regression guard until the verified-cleanup pass drops the tag and the `assumeFail` scaffolding. | REQ-C-04, REQ-T-01, REQ-T-02, REQ-T-03 |
| TS-I-02 | `IEmbedModesTest` — for each fixture function (incl. one with an integer-valued constant matrix, one with subfunctions, one with a rolled loop): generate with `embed_mode` 'c', 'l', 'i'; assert numeric equality across modes, absence of `global`/`load(` in 'l'/'i' text, absence of `.mat` for 'i'. | REQ-T-04, REQ-C-05/06/07 end-to-end |
| TS-I-03 | `IReproTest` — regenerate twice, compare modulo timestamp lines; `overwrite=0` refusal; `opts.path` placement and calling-dir cleanliness. | REQ-T-06 |
| TS-I-04 | *(planned)* `ISecondDerivTest` — gradient+Hessian through `adigatorGenHesFile` for the `logsumexp` and `gapfun` fixtures, checked against **analytic** Hessians (an FD-independent enhancement). Hessian correctness is already guarded without it: TS-I-01 (shape + exported structure + FD), TS-I-12 (`HessianCSC`), TS-I-13/14/15, and the CasADi oracle TS-S-05. | REQ-T-01, REQ-C-04 |
| TS-I-05 | `ILevelSelectTest` — the `DER_LEVELS` output-selection option (roadmap R7a, issue #21; ADR-0005): wrapper signature trimmed to the requested levels (`nargout`), each emitted output numerically identical to the full-generation counterpart, the gradient intermediate of a Grd→Hes chain stays `[Grd,Fun]`, the type/range/top-level validation guards, and composition with the embedded pipeline (mode `l`). | REQ-T-02 |
| TS-I-06 | `IEmbedSlimTest` — the `slim_embed` driver end-to-end (roadmap R7b/R7c, issue #21; ADR-0006): generating a structurally sparse Jacobian in coderload mode with vs. without `slim_embed`, asserting the slimmed derivative code drops the unread `_location` metadata, the pruned data is no larger, the numeric result is unchanged (coder-gated runtime check), that the R7c union-copy peephole in the path leaves the result numerically identical in both coderload and inline modes, that the peephole resolves the real (unpruned) `<func>.Gator<D>Data` index tables and parses real generated code without error (the `loadGatorData` layout integration), and that classic mode is a byte-for-byte no-op. | REQ-T-04 |
| TS-I-07 | `IPruneShrinkTest` — wraps the license-free core `tests/offline/prune_shrink_offline_checks.m` (issue #21; ADR-0010), which runs the real `adigatorReferencedIndex` + `adigatorPruneMat` (char/regexp, Octave- and MATLAB-runnable) on hand-written generated-derivative snippets and on the committed `slim1` fixture: per-function `Gator<d>Data.Index<n>` token mapping, the boilerplate table-only reference, comment mentions ignored, conservative keep-all on a dynamic field `Gator<d>Data.(v)` or aliased bare table, and that the prune drops the unread `Index*` (the fixture's orphan `Index7`) while the unshrunk fallback preserves a referenced-but-unindexed table (no zero-field `coder.const(struct())`). | REQ-C-05 (issue #21, ADR-0010) |
| TS-I-08 | `IPeepholeDriverTest` — positive assertion that the R7c union-copy peephole fires **through the real `adigatorSlimEmbeddedDeriv` driver** (issue #44 item 2 / roadmap R10(b); ANALYSIS §2.3(6)). Drives a committed, structurally faithful, genuinely-runnable **synthetic** fixture (`tests/fixtures/collapse/cf_ADiGatorJac.m` + `cf_Jac.m`, the identity `y = x`) — synthetic because adigator's emitter does not produce the ordered-identity *full* fill the peephole collapses (real overmaps are strict partial fills; see ANALYSIS §2.3(6)), so without this every other test would pass even if the driver's peephole call were silently removed. Asserts `info.collapsed >= 1`, that the authoritative rewrite replaced the `zeros`+scatter pair with a `reshape` on disk, and that the driver's numeric round-trip cross-check ran and agreed (`info.checked`). | REQ-T-04 (issue #44 item 2) |
| TS-I-09 | `IEmbedSlimRolledTest` — R10(a) end-to-end (issue #44 item 1): the `slim_embed` driver slices a **multi-subfunction** generated file containing a **rolled `for…end`** (`unroll=0`), which `adigatorSlimDerivFile` previously bailed on. Generates a 3-subfunction Jacobian whose middle subfunction sums via a rolled loop, in coderload mode with vs. without `slim_embed`, and asserts (a) the slice fired across the rolled file — the unread `_location` metadata is gone (proof the conservative bail is lifted, not just a no-op), and (b) the slimmed derivative is numerically identical (`AbsTol 0`) to the unslimmed baseline and equal to the analytic `diag(2x+3)` (coder-gated runtime check). | REQ-T-04 (issue #44 item 1) |
| TS-I-10 | *(planned, R22 — issue #85, ADR-0020)* `INthDerivTest` — the `'nth-derivative'` DerType end-to-end: for a scalar polynomial with known n-th derivatives, generate order `k` for the staged operand classes (scalar/scalar → scalar-var → scalar-fn-of-vector-var → vector → matrix), and assert (a) values vs the analytic n-th derivative + FD, and (b) the `[M·Nᵏ⁻¹ × N]` fold shape + element placement (C-1), reducing to Jacobian at k=1 and vector-Hessian at k=2, and (c) the Decision-6 host utilities — `dvp(D,V)` contracts one order (a directional-derivative / Taylor-step reconstruction agrees with direct evaluation) and `unfold(D)` ↔ the flat fold is lossless. Staged as R22 builds each slice. | REQ-T-01, REQ-T-02 |
| TS-I-11 | *(planned, R24 — issue #83, ADR-0021)* `ISplitDataTest` — the inline `split_data` two-file form: generate derivative + data as separate source files and assert the C-4 invariants hold in **both** (no `global`/`load`/`.mat`/`coder.load`), the result is numerically identical to the merged-inline and coderload/classic baselines, and that requesting `embed_mode='l'` emits the one-time deprecation warning. | REQ-T-04 |
| TS-I-12 | `IOutputModesTest` — the output-form modes (R5 + R25/#84, ADR-0022; respelled to CSC by #192/ADR-0030): `der_output='csc'` returns the value vector reconstructing (via `adigatorCSCToSparse` over `output.<Role>CSC`) to the dense Jacobian/Hessian for scalar **and** `m>1` vector functions and the scalar-of-matrix remap, with no dense projection or `sparse()`; `adigatorGenJtVFile` computes `Jᵀv`. Pins **decision b** (`derOutputSelectsTopOrderOnly` — `der_output='csc'` flips only the top-order Hessian; the companion gradient stays matrix; the removed `jac_output`/`'nonzeros'` spellings error) and the forward-gradient `[Grd, Fun]` name convention. | REQ-T-11, REQ-T-02 |
| TS-I-13 | `IConstStructFieldTest` — regression guard for **B17** (ANALYSIS §1.3c): a numeric field of a **constant struct** assigned in the function body must generate and match FD (a spurious `.f` formerly produced silent-broken codegen). | REQ-T-01 |
| TS-I-14 | `IConstCellFieldTest` — regression guard for **B22** (the constant-**cell** analog of B17): a numeric element of a constant cell assigned in the body generates and matches FD (classic path). | REQ-T-01 |
| TS-I-15 | `ICondAuxParamTest` — regression guard for **B18**: an `if` whose condition is arithmetic on constant/aux **struct-parameter fields** generates and matches FD on both branches (no longer reproduces — resolved by R8 struct-input support; guard only). | REQ-T-01 |
| TS-I-16 | `ISymbolicIndexTest` — **B19 / B20** actionable-error guard (ADR-0024): data-dependent / symbolic indexing (a `while`-counter or aux-valued subscript) raises an **actionable** error naming the construct and the logical-weight-sum rewrite — never a wrong derivative (REVIEW_CONTEXT principle 1); covers the `subsref`/`subsasgn` sites **and** the `sparse()`/`diag()` sites (#121 — formerly cryptic, id-less upstream errors); also scopes the B19 `if`-guarded over-approximation residual (#108). | REQ-T-07 |
| TS-I-17 | `IEmbedUnsupportedTest` — the **ADR-0023 rev 2026-07-04** embed-mode source-scan gate (B21 `load` / B22-in-embed cells): embed generation **warns** (`adigator:embed:unsupportedConstruct`) on a user's cells / `load` / `global`, emits the construct **verbatim**, and still generates — with the embed Jacobian numerically identical to classic (AbsTol 0) — while classic mode stays silent and a clean function warns not at all. | REQ-T-04 |
| TS-I-18 | `IRevGradTest` — `adigatorGenRevGradFile` (roadmap R4, ANALYSIS §3.4): reverse-mode adjoint gradients of scalar costs (log-sum-exp, least-squares with mtimes, structural ops with duplicate gather / scatter / concat, unrolled-loop variable reuse) vs analytic + FD; the scope guards (two derivative inputs, vector output, rolled loop, unsupported op, matrix `/`); and the fail-fast overwrite + forward-intermediate cleanup (#121-M6). | REQ-T-01 (reverse mode) |
| TS-I-19 | `IRevEmbedTest` — the `'gradient-reverse'` DerType through `adigatorGenDerFile_embedded` (R16b): cross-mode `c`/`l`/`i` equality + the C-4 invariants for the reverse gradient, in both the indexed and the dense zero-ROM regimes. | REQ-T-04 (reverse embed) |
| TS-I-20 | `ILoopboundTest` — the `LOOPBOUND` runtime-loop-bound option (R3, #6 Tier 1): generate at `Nmax`, evaluate for `n <= Nmax` without regeneration with exact structural zeros beyond `n`, the padding-benign contract and the `assert(n <= Nmax)` guard. Since B35 also pins the guard's **position** (`guardPrecedesEveryBoundDependentSize`): it must be the first body statement, ahead of every reference to the bound — the license-free **proxy** for the ERT acceptance TS-S-06 proves but hosted CI cannot run (§3.2, ADR-0034). It is a proxy, not a verification: REQ-T-10's criterion is `ecoder` codegen exit-success, which a text check cannot satisfy — TS-S-06 remains what verifies REQ-T-10 here. | REQ-T-02 (loopbound) |
| TS-I-21 | `INDParamTest` — the N-D parameter veneer (R2, #11 Level 2): `adigatorCreateAuxInput([m n K])` folded to 2-D, `B(:,:,k)` slicing as affine column windows, Jacobian vs analytic + FD, 3-D and folded-2-D acceptance. | REQ-T-01 (N-D params) |
| TS-I-22 | `IStructInputTest` — struct inputs carrying the VOD / aux data (R8, #24 scope A): flat + nested-struct Hessian, vector-function Jacobian, and `c`/`l`/`i` cross-mode equality. | REQ-T-01, REQ-C-04 (struct inputs) |
| TS-I-23 | `IAllocationTest` — the allocation-over-time headline example (R1): per-(actuator, time) terms vectorized over the `N*K` product fold, assembly wrappers for both reduction directions, one generated file verified across several `(N,K)` pairs. | REQ-T-01, REQ-T-08 (allocation) |
| TS-I-24 | `IConcatLoopLiteralTest` — regression guard for **B28** (ANALYSIS §1.3f, #168): a numeric literal in a `vertcat` inside a **rolled-loop print context** (an `unroll=0` `for`, or a subfunction printed as a loop) must generate without a spurious `.f` and match FD — a formerly broken-file bug; a horzcat control guards the vertcat-vs-horzcat asymmetry the fix relies on. | REQ-T-01 |
| TS-I-25 | `ICscOutputTest` (#192, ADR-0030, R31) — the CSC contract end-to-end: `der_output='csc'` returns the `Nnz×1` value vector whose CSC-metadata reconstruction exactly equals the matrix-mode derivative; classic/inline cross-mode CSC values identical; FD/analytic agreement; shape coverage per the #192 acceptance (sparse+dense Jacobians, `[n,1]` gradients, scalar + vector-fold Hessians, remap cases, empty columns + partially-constant/structural-zero derivatives, single-row/column, loopbound at `n<Nmax` with padded structural zeros); asserts the `adigatorBuildCSC` permutation is **identity** (`isIdentity == true`) on representative Jacobian/gradient/Hessian cases — a tripwire so a future `nzlocs` ordering change cannot silently introduce the constant gather; generated-code checks (no `sparse(`, no dense scatter, no runtime sort/search; metadata not returned per call). | REQ-T-03, REQ-T-11, REQ-T-01 |
| TS-I-26 | `IZeroHessianTest` — regression guard for **B32** (ANALYSIS §1.3h): a structurally-zero (locally-linear-objective) Hessian must **generate and run to an exact all-zero Hessian**, not crash. Scalar objectives (`n=1..4`: `y=x(k)`, `sum(x)`, affine) and a linear vector function generate + run to zeros of the correct returned shape (`n×n` / `[m*n×n]`); the file uses the literal-zero short-circuit (no `dxdx_location` scatter) while the **companion gradient still emits and is nonzero**; a mixed quadratic+linear and a `v.'*v` dot still yield the correct **non-zero** Hessian (the anti-mis-zero check — asserts values, not just shapes); `der_output='csc'` returns an empty stream with `HessianCSC.Nnz==0`; both embed modes generate and the inline artifact runs to zeros. Found by the #38 Phase C `mcGenExprTree` fuzzer. | REQ-T-01, REQ-T-02 |
| TS-I-27 | `IStructArrayNamingTest` — regression guard for **B29–B31, B33–B34** (ANALYSIS §1.3g): the `@cadastruct` fallback-naming arm taken when a struct-array op's result is an **unnamed intermediate**. A struct-array concat whose result is an unnamed intermediate (`hlp([s; s]')`) drives the arm end-to-end and must generate, run, and yield the **correct** derivative (`2*sum(x)` → `[2 2 2]`, analytic-exact) — it previously threw `Unrecognized function or variable 'NDstr'`; the named struct-array concat shapes must keep generating; plus two static guards — the empty-eval flag is spelled correctly in `repmat.m`, and **no `@cadastruct` function scope uses `NDstr` without assigning it** (comment-stripped; this guard is what found B34 in `subsref.m`, whose only assignment lives in the `ForSubsRef` subfunction). Found via the shipped-surface inventory (`docs/vv/cada-surface-inventory.md`). | REQ-T-01, REQ-C-03 |
| TS-I-29 | `IRolledOvermapWidthTest` — **B37** (ANALYSIS §1.3k, issue #217, [ADR-0036](decisions/ADR-0036-overmap-directed-pruning-rolled-printing-run.md)): the printing run of a rolled loop must not carry a second-derivative pattern wider than the loop overmap it is about to be squeezed into. The **license-free** half of TS-S-09's #217 catch: the n² stack temporary was gathered *through* an n² static second-derivative index table, so `Gator2Data`'s width tracks the defect exactly and needs no toolchain — asserted both as a magnitude (`<= 4n`) and as a **growth law** (doubling n must about double it, not quadruple it), at n = 8 and 16 where the pre-fix tables were 64 and 256. `Gator1Data` is deliberately *not* asserted on: its per-iteration mask table is `[nzover x niters]`, quadratic by construction in a rolled loop, in int8 ROM rather than stack doubles. Values are pinned too — the diagonal case against its closed form and finite differences, and a **genuinely dense** rolled Hessian (`y = y + sum(x)*exp(x(k))`) against finite differences, which is the over-pruning guard: an over-eager prune would silently zero real off-diagonal terms (principle 1). That dense case additionally asserts its own width comes out **quadratic**, so it proves the prune ran over a wide pattern and kept it rather than being a second diagonal case in disguise. Plus a **static** guard (`pruneGateStaysInStepWithTheRemapGate`): the prune is safe only because `cadaOverMapTargetNz` gates on the same `OVERMAP.FOR(id,1)` + `NAMELOCS(id,3)` pair `cadaOverMap` uses to decide whether it remaps at all, so that mirror is asserted (comment-stripped, verified to discriminate) rather than left to vigilance — ADR-0036's "keep in step" obligation made mechanical. | REQ-T-01, REQ-T-10 |
| TS-I-30 | `IScatterPrototypeTest` — **R21 acceptance reference** (issue #80, [ADR-0019](decisions/ADR-0019-rolled-embeddable-path-scatter-deferred.md); engine-v2 analysis §3.2, experiment E6): the fixed-size **scatter** form — per-iteration operand width `nz_k`, result scattered through a position map — must compute **exactly** what today's rolled emission computes. One padded artifact at `Nmax=16`, five runtime trip counts including `n=1,2` (where small-`n` structural collapse would most plausibly diverge), compared at `AbsTol 0`; the reference is independently pinned against the closed form and finite differences so the class cannot certify a shared error, the padded tail is required to be a structural zero (HZ-3), and the `nz_k = 1` premise is read off the emitted mask so the equivalence cannot pass vacuously. **License-free** — E6's footprint half (ROM 4400→160 B, stack 352→96 B) needs Coder and cannot run on hosted CI (§3.2); the value half is what principle 1 turns on and needs no toolchain. **Two anchors:** the allocation shape (`nz_k = 1`, identity map) and a pair shape (`y = sum_k x(k)*x(k-1)`, `nz_k = 2`, map `[c; c+1]` — width > 1 and not the identity, so the gather/compute/scatter machinery is genuinely exercised). **Scope:** neither reaches **HZ-1** (duplicate rows within one column), because `[c; c+1]` has distinct rows — covered instead by the RUNFLAG-1 census, ANALYSIS §2.5: 2130 observations across the repo's own suites plus adversarial shapes, **zero** duplicate columns, with a structural reason (`cadaunion` → `sparse`+`find`). Exists as a test rather than a `bench/` script because ADR-0019's O(n²) stack figure was quoted into durable documents from an unreproducible measurement, did not reproduce, and had to be retracted (#216). | REQ-T-01, REQ-T-02 (padded structural zeros) |
| TS-I-31 | `IVectorizedFenceTest` — **B40 self-healing tripwire** (ANALYSIS §1.3n; issue #6 Tier 2): a contraction OVER the vectorized (`Inf`) dimension (`x'*x`) escapes `mtimes`' own guard, which keys on the *result* dims (`mtimes.m:129`), and dies in a MATLAB builtin at `:162`; and the eleven designed vectorized refusals are bare `error('...')` with **no identifier**, so none is programmatically catchable. Pins only that the failure is **not ours** — deliberately NOT `MATLAB:nonaninf`, a MATLAB-internal id and an artifact of `true(...,Inf)`, the unstable kind #226 refused to pin. Either half of B40 being fixed makes it fire and names what to retire. Asserts the refusal still happens first, so it cannot pass by the engine starting to ACCEPT the reduction — which would be principle 1, not diagnostics. License-free. | REQ-T-07 (clean errors) |
| TS-I-28 | `ISpecializedTripCountTest` — **B36** (ANALYSIS §1.3j, issue #210): a loop range naming a main-function input specializes the generated file to one trip count, and the file must state it. The guard is the **first** body statement and uses `==` (not `loopbound`'s `<=`); a call above the specialized count errors instead of silently returning the analyzed problem's answer; a declared `loopbound` name keeps `<=` and its padded semantics; a loop bound that is a **local**, not an input, earns no guard. The load-bearing case is **3rd order**: from level 2 the source's loop header is already a literal, so the parameter name survives only by recognizing, dropping and re-recording the previous level's guard — exactly one guard per level, with `f`/`dx`/`dxdx`/`dxdxdx` analytic-exact on `sum(x_k^3)`. 2nd order is where that path first runs; 3rd is where it runs TWICE, which is what distinguishes a one-shot recognizer bug from a cumulative one. **Route 1 (B38, #213)**: the same silent-wrong one call deep - `main(x,N)` handing `N` to a subfunction that loops on it - closed by **interprocedural resolution** rather than by loosening the main-function gate (which is what stops a shadowing parameter forging a guard, and whose pin must keep passing). A guard is earned only when **every** call site is in the main function and passes the same *bare identifier*; resolution follows the argument, so `main(x,M)` guards `M` even where the callee spells it `N`. The caller check is load-bearing: an argument names something in the CALLER's scope, so a site inside another subfunction would resolve by name equality - the shadowing forge one hop deeper, firing on code that is correct for every N. Fail-closed and pinned on: a two-hop local, an expression argument, a local, and **disagreeing call sites** (one printed body serves all sites). Survives to 2nd order via `adigatorGenHesFile` (one guard per level, `sum(x^3)`->`3x^2`->`diag(6x)` exact); 3rd order is **impossible for this shape** because re-differentiating a subfunction-calling generated file fails for pre-existing, unrelated reasons - that boundary is itself pinned, so restoring the 3rd-order case is a red test away. 4(a) (B39, #213)**: a second loop over a declared `loopbound` name whose trip count does NOT match the declared maximum (`for a = 1:N` alongside `for b = 1:N-1`) matched no bound, took a literal header inside a runtime-bound file, and was silently wrong for every call below the maximum - the file's own `assert(N <= Nmax)` being satisfied by exactly those calls. Refused for an EXPRESSIVE reason: a `1:N-1` header would be correct under the file's own assert, but matching is by trip-count value and only `1:<name>` headers can be emitted (affine bounds are #6 Tier 2), so generation now **refuses** with `adigator:loopbound:rangemismatch`. Narrowed to the main function and to ranges that NAME a bound - a literal `1:3` and a field `1:p.N` still generate; one level of indirection (`M = N-1`) still escapes, recorded as residual. Pinned both ways: the mismatched shape errors, and two matching loops / a deliberate literal `1:3` / the ordinary single-loop case all still generate with padded semantics intact. | REQ-T-01, REQ-T-02 |

### 2.3 System / validation tests — `tests/system` (TS-S)

Validate the tool against user-level intent. Run nightly and on `master`
merges; license-gated jobs skip cleanly when products are unavailable.

> **On hosted CI the Coder-gated rows below never actually run** — Coder and
> Embedded Coder are unlicensed there, so TS-S-02 / TS-S-06 and the codegen
> halves of TS-S-03/04 are *Filtered* inside a green job. They are verified by a
> **local** run only; see §3.2 "CI cannot verify codegen". (TS-S-05 is *not*
> affected: `SCasadiOracleTest` uses classic `'c'` mode deliberately so it needs
> no Coder — it runs fully wherever CasADi is present.)

| ID | Test | Validates | Gate |
|----|------|-----------|------|
| TS-S-01 | `SExamplesTest` — run the curated examples headless (seeded RNG); assert completion and spot values (arrowhead/polydatafit vs FD, pipg/structinput/brusselator). Plus a **completeness guard** (`discoveryCoversEveryExample`, issue #69): the shared `tests/helpers/discoverExamples` (a mechanical `examples/**/main*.m` glob + manifest of non-`main` entries / per-example requirements — the same source of truth `examples/runAllExamples` sweeps) must agree with this test's curated + smoke-acknowledged lists, so a newly added example can't be silently un-run. | REQ-T-08, REQ-T-01 | Optimization Toolbox for the solver examples; others base MATLAB |
| TS-S-02 | `SCodegenTest` — **Embedded Coder (ERT)** `codegen -config:lib,ecoder` (and MEX) the 'i'-mode generated gradient, run MEX vs MATLAB vs analytic equality. The embeddable static-lib build goes through ERT (the strict target — #80 R20b, plain Coder was masking ERT-only gaps); the MEX build stays MEX for the runtime-equivalence check. Two points: the default (full, unshrunk embedded data) and a `slim_embed=true` point (issue #21) that puts the slice-before-prune shrunk data through the same round-trip, proving the dropped `Index7` leaves the compiled result unchanged. The equivalence check runs the hand-rolled `codegen`+`verifyEqual` path today; migrating it to `matlabtest.coder.TestCase` where MATLAB Test is licensed (R2023a+) is *(planned, R15 — ADR-0014, issue #64; no `matlabtest` asset exists in the repo yet)*. The ERT lib build is guarded on the Embedded Coder license, so a Coder-only runner still verifies the MEX equivalence (REQ-T-05) at its true floor; only the ERT lib build (REQ-T-10) needs Embedded Coder. Also carries the **B32 zero-Hessian codegen guards** (ANALYSIS §1.3h): a structurally-zero (linear-objective) inline Hessian compiles + runs to zeros via MEX (REQ-T-05) and builds under ERT in both matrix (`Hes = zeros(n,n)`) and csc (`Hes = zeros(0,1)`, zero-sized — the shape ERT is strictest about) modes (REQ-T-10). | REQ-T-05, REQ-T-10 | MATLAB Coder (MEX equivalence); Embedded Coder for the ERT lib build; MATLAB Test (preferred path) |
| TS-S-03 | `SReleaseMatrixTest` — full TS-U + TS-I suite on MATLAB releases {R2022a (floor), latest}. | REQ-T-01..07 on supported releases | nightly only |
| TS-S-04 | `MCSmokeTest` + `tests/montecarlo/mcCampaign` — randomized-function campaign over the generators (affine / quadratic / flat shape-fuzz, and the **nested typed-AST `mcGenExprTree`** — #38 Phase C — which emits closed-form-free vector-Jacobian *and* scalar-Hessian cases) checked by the tolerance-free oracles (cross-mode exact, known-derivative, sparsity-superset, **param-delivery invariance** — `oracleParamDeliveryInvariance`, the R27/#103 input-topology backstop for the B17/B22 class; **FD secondary** — `oracleFiniteDiff`, now including the **FD-Hessian** path that value-checks the closed-form-free scalar-Hessian cases via two tight 1st-order FD checks, G-vs-FD-of-f and H-vs-FD-of-G, #38 Phase C), plus, where MATLAB Coder is available, a **sampled** `oracleCodegenEquivalence` (**born ERT**, hand-rolled `codegen`+compare) that builds the embedded `'i'` wrapper through Embedded Coder (`coder.config('lib','ecoder',true)`, proving strict-target codegen) plus a MEX and asserts compiled-C ≡ MATLAB over `c.x0` + a few perturbations (ADR-0014, issue #64; `MCSmokeTest.codegenEquivalenceIsClean` runs a tiny deterministic set, the full sampled sweep is a release-checklist `mcCampaign` including this oracle). Migrating it to the `matlabtest.coder.TestCase` supported API + `GeneratedCodeCoveragePlugin` generated-C coverage is *(planned, R15 — needs MATLAB Test R2023a+)*. Failures feed delta-debug shrinking and automatic fixture promotion. `MCSmokeTest` runs a fixed-seed, fixed-iteration subset in the extended (per-merge) suite; the unbounded campaign is an opt-in local / release-checklist run, and the codegen-equivalence oracle (sampled, license-gated) runs only in that fuller run. *(Issue #38, ADR-0007, roadmap R9 / R14 / R15; codegen oracle issue #64, ADR-0014.)* | REQ-T-09 (cross-validates REQ-T-01..05 at scale) | base MATLAB (Coder / MATLAB Test oracles skip-clean) |
| TS-S-06 | `SRolledErtCodegenTest` — **ERT regression guard** (#80 Gap B / Path A): the rolled (`unroll=0`) `scostfun` gradient + Hessian must codegen under the strict shared Embedded Coder config (`adigatorCoderConfig('GenCodeOnly',true)`, ADR-0033) at **n=32** — the size where identical index tables get de-duplicated, the regime where the old `S.x.IndexN = S.x.IndexM` static-data self-alias broke ERT ("field added after struct read"). Pins ERT *acceptance* end-to-end (the unit test `UEmbedMfileTest` pins only the emitted form). Coder + Embedded Coder gated; skips clean without the licenses. **Also** (B35, ADR-0034) `loopboundGradientErtCodegenStaticMemory`: a `loopbound` gradient must code-generate with `EnableDynamicMemoryAllocation = false` — the no-heap regime the target actually runs in, and the setting that made the too-late runtime-bound guard visible (with the heap enabled the file generates either way and the assertion proves nothing). | REQ-T-10 | MATLAB Coder + Embedded Coder (skip-clean) |
| TS-S-09 | `SStackScalingTest` — **the embeddability gate** (#80a-2, ADR-0035): a generated derivative's max stack must stay within a **per-case tolerance** (1.5x at parity, 4x where a bounded constant-factor gap is understood) of the hand-written analytical derivative of the same function (`bench/showcase/analytic/`, themselves FD-checked by TS-S-07/`SDerivShowcaseTest`), over a size sweep. Closes REQ-T-10's necessary-but-not-sufficient gap: exit-success says the file builds, this says it does not carry runaway stack overhead versus optimal hand code. (It bounds the generator's overhead; it is not an absolute guarantee against a given device's stack - no target is declared, ADR-0035.) Measured at n=64: vectorized gradient **1.00x** (byte-identical to hand-written), vectorized Hessian 1.05x, **subscripted Hessian 1.03x**, `vvecfun` Jacobian 2.64x - a bounded constant factor, `(112+24n)/(112+8n)` -> 3.0, not an asymptotic gap. The subscripted Hessian was this gate's first catch and shipped as a self-healing `KnownIssue` pin on issue #217 at **28.6x (n=32) / 63.4x (n=64, 37.5 KB of stack)** while ERT-codegenning cleanly and passing TS-S-06 - exactly the hollow milestone. [ADR-0036](decisions/ADR-0036-overmap-directed-pruning-rolled-printing-run.md) closed it (37,552 -> 608 B at n=64, i.e. `96+8n`, the same series as its vectorized twin), so it is now an ordinary **parity** assertion at 1.5x, no longer tagged. Coder + Embedded Coder + standalone `gcc`/`size` gated; ~170 s. **Local only** (§3.2); `tests/ci_ert.m` is the release-attestation entry point. Its license-free companion is TS-I-29. | REQ-T-10 | MATLAB Coder + Embedded Coder + gcc/size (skip-clean) |
| TS-S-10 | `SGenericBoundFoldingTest` — **R6 Tier-2 / Route B premise** (issue #6; engine-v2 analysis §4, experiment E2): a generic kernel carrying the three constructs Route B would emit (`zeros(N,1)`, an affine `uint32(reshape(1:1:N,N,1))` index generator, `for k = 1:N`) compiled with `coder.Constant(N)` under the strict no-heap profile must carry **no `static const` table and no `.rdata` at all** — the generator is eliminated into the loop induction variable, not folded into a table — while the same source with a **runtime** `N` keeps an index-materialization local and strictly more ROM (the non-vacuity contrast). Asserts properties, not byte counts, which are toolchain-specific. **Coder-gated, local-only** (§3.2). *Verifies a design premise, not a shipped requirement:* it guards a claim about the **toolchain** that a Coder upgrade or config change could silently invalidate while Route B rested on it. Deliberately mapped to no REQ — adding one is a maintainer decision (CLAUDE.md §4) and should wait until/unless R6 goes. | *(none — design premise; see note)* | MATLAB Coder + Embedded Coder + standalone gcc/size (skip-clean on either) |
| TS-S-05 | `SCasadiOracleTest` — **independent-oracle** cross-check: ADiGator's generated derivative vs **CasADi** (symbolic expression graph — a method independent of source transformation) on the *same unmodified* source m-file, compared on reconstructed dense values. Battery: `vvecfun/jacobian`, `scostfun/{gradient, gradient-reverse, hessian}`, `vcostfun/gradient` (`vfun` omitted — not `SX`-consumable; covered by `vvecfun`). Tool-gated: skips cleanly when CasADi is absent; CasADi binaries are not committed (uses whatever is on the MATLAB path, or `CASADI_DIR` if set). *(Issue #87, ADR-0018; the independent ground truth for the #80 v2 engine work.)* | REQ-T-09 (independent cross-validation of REQ-T-01..05) | base MATLAB; CasADi (skip-clean) |
| TS-S-07 | `SDerivShowcaseTest` — pins `bench/derivShowcase.m` (R17a): the all-axes MATLAB-level complexity/correctness grid (embed_mode × slim × unroll × DerType) that emits `bench/SHOWCASE.md`, with each cell gated for correctness against the analytic derivative. | REQ-T-09 (showcase, R17a) | base MATLAB |
| TS-S-08 | `SCscMetadataTest` — pins `bench/cscMetadataSize.m` (#192, ADR-0030 phase-C bench, `bench/SHOWCASE.md` ## CSC pattern metadata): the exported CSC pattern index count is `nnz+ncols+1`, smaller than the removed two-copy surface (coordinate `*Locs` `2·nnz` + sparse `*Structure`), beats coordinates outright when `nnz>ncols+1`, and pins each shape's structural `nnz` in closed form (gradient `n`, arrowhead `3n−2`, diagonal `n`) so an overmap-widened pattern (B23/B27 class) trips here. Base MATLAB, no Coder; runs in the **extended suite (per-merge)** like TS-S-07, not the PR gate. | REQ-T-09 (bench), REQ-T-03 | base MATLAB |

| Requirement | Verified / validated by |
|-------------|-------------------------|
| REQ-T-01 | TS-I-01, TS-S-01, TS-I-13, TS-I-14, TS-I-15, TS-I-26 (zero/linear-objective Hessian, B32), TS-I-27 (@cadastruct fallback naming, B29-B31/B33-B34), TS-I-28 (specialized trip count, B36), TS-I-30 (R21 scatter acceptance reference), TS-I-29 (rolled overmap width, B37); TS-I-04 *(planned)*, TS-I-10 *(planned, R22)*, TS-I-25 |
| REQ-T-02 | TS-I-01, TS-I-05, TS-I-12, TS-I-20, TS-I-30 (padded structural zeros), TS-I-26 (zero-Hessian returned shape), TS-U-19 (loopbound); TS-I-10 *(planned, R22)* |
| REQ-T-03 | TS-I-01, TS-U-20; TS-I-25, TS-S-08 |
| REQ-T-04 | TS-I-02, TS-I-06, TS-I-08, TS-I-09, TS-I-17; TS-I-11 *(planned, R24)* |
| REQ-T-05 | TS-S-02; cross-validated at scale by the TS-S-04 `oracleCodegenEquivalence` (born-ERT, sampled, hand-rolled `codegen`+compare; ADR-0014). The `matlabtest.coder` supported-API migration is *(planned, R15)* |
| REQ-T-06 | TS-I-03 (byte-reproducible modulo timestamp lines), TS-U-21 (generation-stamp determinism) |
| REQ-T-07 | TS-U-08, TS-I-16, TS-I-31 (B40 vectorized-fence tripwire), TS-U-25 (`adigatorGenInterp2pp` input-check identifiers) |
| REQ-T-08 | TS-S-01 |
| REQ-T-09 | TS-S-04, TS-S-05, TS-S-07, TS-S-08 |
| REQ-T-10 | TS-S-06 (rolled-form ERT acceptance, #89), TS-S-09 (stack overhead vs hand-written, ADR-0035), TS-I-29 (its license-free companion — rolled overmap width, B37/ADR-0036); TS-S-02 migrated to the ERT `ecoder` target (#92); TS-S-04 (MC oracle) spec'd born-ERT (ADR-0014 amended, R20c; oracle implementation is R15); issue #80 |
| REQ-T-11 | TS-I-12 (Hessian CSC value-vector/`HessianCSC` + the `Grd` name fix, R25/#99 respelled by #192); TS-I-25 (CSC contract, ADR-0030); phase-2 support-matrix + per-level selection *(planned, R25)* |
| REQ-C-01 | TS-U-01 |
| REQ-C-02 | TS-U-02 |
| REQ-C-03 | TS-U-03, TS-I-27 (`@cadastruct` fallback naming, B29-B31/B33-B34) |
| REQ-C-04 | TS-I-01; TS-I-04 *(planned)* |
| REQ-C-05 | TS-U-04, TS-I-02, TS-I-07 |
| REQ-C-06 | TS-U-05, TS-I-02 |
| REQ-C-07 | TS-U-06, TS-I-02 |
| REQ-C-08 | TS-U-07 |
| REQ-C-09 | TS-U-08 |
| REQ-C-10 | TS-U-09 |
| REQ-C-11 | TS-U-16, TS-U-22 |
| REQ-C-12 | TS-U-24 |
| REQ-C-13 | TS-U-23 |

Bug-to-test mapping (test ↔ `docs/ANALYSIS.md`): B1→TS-U-04, B2→TS-U-05,
B3/B4→TS-U-06, B7/B8/B9/B10→TS-I-01, B11/B12→TS-U-07, B13→TS-U-08;
B17→TS-I-13, B18→TS-I-15, B19/B20→TS-I-16, B21+B22(embed)→TS-I-17,
B22(classic)→TS-I-14. All of these are now fixed / mitigated / won't-fix / documented-limitation
(`ANALYSIS.md` §1.5) — the B19 `if`-guarded over-approximation residual excepted
(#108); the tests are the regression guards rather than known-issue tripwires
(TS-I-01's B7–B10 cases self-heal — see above).

### 2.4a Reuse of existing validation assets

The suites are built on what the repository already validates with, rather
than parallel new machinery:

| Existing asset | Reused as |
|----------------|-----------|
| FD harness in `tests/legacy/test_unarymath_rules.m` (perturbation, tolerance, singularity exclusion) | The unary-rule points/tolerance live in TS-U-01; a shared central-difference Jacobian/Hessian oracle `tests/helpers/fdcheck.m` is used by TS-U-02/03 (TS-U-01 and TS-I-01 keep equivalent inline FD). |
| `examples/jacobians/arrowhead/main.m` (ADiGator vs FD and compressed FD) | TS-S-01 case with the existing comparison promoted from printed output to an assertion; small `N` for PR-speed, large `N` nightly. |
| `examples/jacobians/polydatafit/main.m` (FD comparison) | TS-S-01 assertion case. |
| `examples/stiffodes/brusselator/main.m` (FD comparison) | TS-S-01 assertion case. |
| `examples/hessians/logsumexp`, `examples/optimization/pipg` (`gapfun` + analytic structure), brachistochrone | Fixture functions for TS-I-01/02/04 (known analytic gradients/Hessians, struct inputs, aux inputs, subfunctions). |
| `util/adigatorUncompressJac.m` / `adigatorColor.m` round trip | Compression sanity case inside TS-I-01. |

New fixtures are only written where no example covers the case — chiefly
the degenerate shapes in TS-I-01 (row-vector inputs, matrix-of-scalar,
vector-output Hessians with m≠n) that the bug analysis showed are exactly
the untested paths.

---

## 3. CI implementation (GitHub Actions)

### 3.1 Workflows

Every GitHub Actions *job* runs on a fresh runner and pays the MATLAB
install/license handshake again, while *steps* within a job share one
install. The PR pipeline is therefore a single job with sequential steps
(lint is cheap and fails fast before the test steps), and parallel jobs are
reserved for the nightly workflow where the product set or release actually
differs.

**`.github/workflows/ci.yml`** — on `push` to `master` and all PRs:

```yaml
jobs:
  test:                       # one MATLAB install for the whole PR gate
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: matlab-actions/setup-matlab@v2
        with: { release: latest, cache: true }
      - name: Lint (TS-U-09)
        uses: matlab-actions/run-command@v2
        with: { command: "addpath('tests'); ci_lint" }
      - name: Unit tests (TS-U-01..08)
        uses: matlab-actions/run-command@v2
        with: { command: "addpath('tests'); ci_gate('unit', 'results/unit.xml')" }
      - name: Integration tests (TS-I-01..04)
        if: success()
        uses: matlab-actions/run-command@v2
        with: { command: "addpath('tests'); ci_gate('integration', 'results/integration.xml')" }
      - uses: actions/upload-artifact@v4
        if: always()           # JUnit+coverage always; generated files on failure
        with: { name: ci-results, path: results }
```

**Why `run-command`/`ci_gate` and not `run-tests`.** The action cannot put
`tests/` on the MATLAB path, and a test class whose base class
(`AdigatorTestCase`) will not resolve is dropped from the suite **silently** —
it does not fail and it is not filtered, it disappears, and the run still
reports `0 Failed, 0 Incomplete` against a smaller total. That is not
hypothetical: **every `AdigatorTestCase` subclass was missing from both gated
folders — 16 tests across 5 classes** (unit 201 → 195, integration 170 → 160),
including TS-I-29/30/31 (the #217/B37 regression net, the R21 acceptance
references, the B40 tripwire) and, pointedly, `UTestPathHygieneTest` — the #82
meta-test that exists to catch a class forgetting its `PathFixture`. The guard
against path-related silent test loss was itself silently lost to a path
problem. Several PRs asserted hosted CI covered these. The coverage step was no
backstop: it adds the path but `ci_coverage` discards the run result and errors
only on a coverage-rate regression.

`ci_gate` adds **only** `tests/` — never `genpath`, so per-class `PathFixture`
declarations stay load-bearing (ADR-0017, the #81 clean-path lesson) — and
calls `ci_suiteGuard`, which fails if any test class file contributes no tests.
That guard is per class rather than a suite-size count: a count needs bumping
on every added test and still misses "class A vanished while class B grew".
`ci_local` runs the same guard, so it cannot hold on CI and not locally.

(`cache: true` additionally caches the MATLAB installation across runs of
the same release, cutting the remaining setup time.)

**Docs-only skip.** The `test` job runs on every pull request — so the
required check always reports — but its first step diffs the PR against its
base and, when *every* changed path is under `docs/` or ends in `.md`, skips
the MATLAB setup + lint + test + coverage steps. The job still succeeds, so
the required check stays green without paying the (dominant) MATLAB install,
and a docs-only diff cannot change any lint/test outcome anyway. The filter is
conservative by direction: any non-docs path (including `.github/`, `tests/`,
`*.m`) runs the full gate, and `push` events always run — an unnecessary full
run is harmless, skipping when code changed is not. (A PR that edits the
workflow itself therefore runs the full gate, since `ci.yml` is not a docs
path.)

**User-guide PDF (`docs-pdf.yml`).** A separate, non-gating workflow compiles
the LaTeX user guide (`docs/userguide/`, via a TeXLive container running
the `makepdf.sh` pdflatex/bibtex sequence) and commits the regenerated
`docs/userguide/ADiGatorUserGuide.pdf`. It is path-filtered to `docs/userguide/**`,
so it only runs when the guide sources change — a plain `paths:` filter
suffices here precisely because it is **not** a required check (the in-job diff
trick is only needed for the required `test` job). To avoid pushing to the
protected `master` branch (which would require a GitHub App / PAT / bypass), it
runs on pull requests and commits the rebuilt PDF **back to the PR branch**
using the built-in `GITHUB_TOKEN`, so the PDF merges into `master` through the
normal PR flow; the job is restricted to same-repo PRs (a fork PR's head branch
is not in this repo and its token is read-only, so it is skipped cleanly rather
than failing). The build is reproducible (`SOURCE_DATE_EPOCH` /
`FORCE_SOURCE_DATE` pin pdftex's timestamps), so an unchanged source yields a
byte-identical PDF and the commit step no-ops — only a genuine guide-source
change produces a PDF commit. Because a `GITHUB_TOKEN` commit does not retrigger
workflows, that one PDF commit leaves the `test` check stale on the new head;
re-run `test` before merging if branch protection requires it.

**`.github/workflows/extended.yml`** — runs the heavy suites on every push
to `embedded` (i.e., on merge) and on manual dispatch.

*Implementation note (supersedes the cron design below):* the plan
originally scheduled these suites nightly. The cron was dropped at
implementation time: its only unique value over push triggers is drift
detection on an *idle* repository (new `latest` MATLAB releases,
runner-image changes, action deprecations), GitHub fires cron only from
the default branch, and this repository's activity pattern makes
push-on-merge coverage sufficient. Re-add a `schedule:` block on the
default branch if idle-repo drift detection becomes wanted. References to
"nightly" elsewhere in this plan should be read as "extended suite (per
merge)".
Jobs are split here only along axes that genuinely need separate installs:
- release matrix `{R2022a, latest}` re-running unit+integration (TS-S-03) —
  different MATLAB versions cannot share an install;
- one job with `products: Optimization_Toolbox MATLAB_Coder` running the
  examples (TS-S-01) and codegen (TS-S-02) steps sequentially on a single
  install; steps check product availability (`license('test',...)`) and
  `assumeFail` → skip rather than error when a product is missing, so the
  same workflow runs on licenses without Coder.
Separately (no extra install axis), a base-MATLAB step in the extended
workflow runs `MCSmokeTest` (TS-S-04) by selecting the `tests/montecarlo`
folder — the fixed-seed, fixed-iteration Monte-Carlo smoke (ADR-0007). It runs
here, **not** in the PR gate or the `ci_local` folder sweep
(`tests/{unit,integration,system}`), because random-seed campaigns must not
gate; `MCSmokeTest` lives under `tests/montecarlo/` precisely so those two
selectors skip it. The unbounded campaign (`tests/montecarlo/mcCampaign`) stays
an opt-in local / release run.

### 3.2 Licensing and runners

- Public repo: `setup-matlab` provides licensed MATLAB on GitHub-hosted
  runners with no further setup (batch licensing is implicit for public
  repos). Private repo: create a MathWorks batch-licensing token and add
  it as the `MLM_LICENSE_TOKEN` repository secret; reference it via the
  `MLM_LICENSE_TOKEN` env on each MATLAB step. Coder/toolbox products must
  be on the license tied to the token.
- If the token cannot cover Coder, run TS-S-02 on a self-hosted runner with
  a local install, kept in the nightly workflow only.

#### CI cannot verify codegen — local runs are required (binding)

**Nothing that compiles executes on GitHub-hosted runners.** Measured
2026-07-29 in a dedicated probe (`ubuntu-latest` / `release: latest`,
`products: MATLAB_Coder Embedded_Coder` — note `extended.yml`'s `full-products`
job requests only `Optimization_Toolbox MATLAB_Coder`): both products **install**
(`ver` lists "MATLAB Coder" and "Embedded Coder") but **neither is licensed** —
`license('test','MATLAB_Coder')` and `license('test','RTW_Embedded_Coder')` are
both **0**, and a strict `coder.config('lib','ecoder',true)` build of a trivial
function fails. **Adding products to the `products:` list does not fix this.**

Two calibrations:

- Base-MATLAB features still work: `coder.load`/`coder.const` resolve, so
  TS-I-02's numeric cross-mode checks *do* run everywhere. It is specifically
  compilation that does not.
- Because the product installs, **`which codegen` now resolves** on a hosted
  runner — so a `which`-only probe is no longer evidence of Coder. That is why
  every gate in the suite ANDs `license('test','MATLAB_Coder')`; do not
  "simplify" one to a `which` check.

Observed on a real `extended.yml` run (`full-products` job, run `30467810852`,
2026-07-29): every codegen test that reached its license gate was *Filtered by
assumption*, each with its own diagnostic — `SCodegenTest` (all methods,
including the ERT lib builds; *"TS-S-02 requires MATLAB Coder"*),
`SCodegenShowcaseTest/cellsCompileAndMatch` (*"MATLAB Coder not available"*),
`SLoopboundPaddingTest` (*"MATLAB Coder / Embedded Coder not available"* — it
gates on **both**, and its ROM assertions need a `gcc`/`size` toolchain on top),
and `MCSmokeTest/codegenEquivalenceIsClean` (*"codegen-equivalence oracle
requires MATLAB Coder"*). **0 failed; the job was green.** `SRolledErtCodegenTest`
(TS-S-06) — the dedicated REQ-T-10 ERT guard — gates its whole class on
`license('test','MATLAB_Coder') && license('test','RTW_Embedded_Coder')`, so it
cannot verify ERT acceptance on a hosted runner either. (Per-run pass/skip counts
are deliberately not quoted here: they shift as test methods are added, so read
the job log rather than trusting a number in this document.)

Consequences, which are binding for anyone reading a green `Extended` run:

- **`REQ-T-05` (compiled-output equivalence) and `REQ-T-10` (ERT acceptance) are
  NOT verified by CI.** Neither is the strict shared codegen config
  (`adigatorCoderConfig`, ADR-0033), the compiled
  footprint / stack measurements (R17c, `measureErtFootprint`), or the born-ERT
  Monte-Carlo codegen oracle (#64). A green `Extended` run says nothing about
  any of them.
- **A green job is not evidence of codegen health** — the skips are *Filtered*,
  which is visible in the log but does not fail anything. Always check the job
  log for `Filtered by assumption` before claiming a codegen property holds.
- **Validation of any codegen/embeddability property must be a LOCAL run** on a
  machine with licensed MATLAB Coder + Embedded Coder (and, for footprint/stack,
  a standalone `gcc`/`size` toolchain). See
  [`CONTRIBUTING.md`](CONTRIBUTING.md) §"Local development & pre-push CI": a
  change touching the generators, the embed pipeline, or the codegen config must
  be validated locally and the result recorded in the PR.
- Moving this into CI needs a **MathWorks batch-licensing token whose license
  includes Coder + Embedded Coder**, or a **self-hosted runner** with a local
  install. Until then the local run *is* the gate; contrast MATLAB **Test**,
  which *is* licensed on hosted public-repo runners (`products: MATLAB_Test`,
  `license('test','MATLAB_Test') == 1`) and so can host the #64 vendor-framework
  and generated-code-coverage work.

### 3.3 Conventions and policies

- **Test layout:** new `tests/{unit,integration,system}` tree using
  `matlab.unittest` classes; existing `tests/legacy/test_unarymath_rules.m`
  is ported into TS-U-01 (keep the FD harness, wrap in test methods).
  Shared fixtures (small user functions, golden patch files) under
  `tests/fixtures`. All generation goes to `TestCase`-managed temp folders
  via `opts.path` so the repo tree stays clean.
- **Known-issue policy:** tests for documented unfixed bugs carry the tag
  `KnownIssue` and call `assumeFail("Known issue Bn, see docs/ANALYSIS.md")`
  so they appear as *filtered* (visible, counted, non-blocking). When the fix
  lands the test becomes the regression guard — either by deleting the
  `assumeFail` in the fix PR, or via the self-healing pattern (the `assumeFail`
  fires only on the buggy outcome, so it stops firing once fixed and the
  trailing assertions run; see `IShapeMatrixTest`). A stale-tag detector that
  fails CI when a `KnownIssue` test unexpectedly *passes* is **planned, not yet
  implemented** in `ci_lint`; until it lands, dropping the tag after a fix is a
  manual cleanup step (the self-healing tests are the current example awaiting
  that pass).
- **Gating:** `lint` + `unit` + `integration` are required checks for PRs.
  Nightly jobs (`examples`, `codegen`, release matrix) are informational
  for the first month, then promoted to required-on-master once stable.
- **Determinism:** seed all RNG (`rng(0)`) in tests and examples; FD
  tolerances chosen per derivative order as in REQ-T-01; no test depends
  on `cd`.
- **Artifacts:** JUnit XML + Cobertura coverage on every run; on failure,
  upload the generated `.m`/`.mat` files for offline diagnosis.
- **Local runner:** a `tests/ci_local.m` entry point runs lint + unit +
  integration (and, license permitting, the nightly suites) in the
  developer's existing MATLAB session — the license-free way to get the CI
  verdict before pushing; optionally wired as a git pre-push hook.

### 3.4 Phased rollout

| Phase | Content | Exit criterion |
|-------|---------|----------------|
| 0 | `ci.yml` with `lint` + TS-U-01 (ported existing test) + one smoke integration case (`gapfun` jacobian, mode 'c', FD check). | Pipeline green on a trivial PR; licensing path proven. |
| 1 | TS-I-01 shape matrix + TS-U-04..08, with `KnownIssue` tags for B1-B13. | All documented bugs pinned by a failing-but-filtered test. |
| 2 | Bug-fix PRs flip their `KnownIssue` tests to hard assertions (B1, B7 first — highest severity). TS-I-02/03; TS-U-06 golden files; TS-U-02/03 FD rule tests. | No remaining `KnownIssue` tags for fixed bugs; integration required check enabled. |
| 3 | `nightly.yml`: examples, codegen, release matrix. | One week of green nightlies; promote to required-on-master. |
| 4 | Coverage ratchet (fail if coverage of `embedding/` + `util/` drops), warning-count ratchet in lint. | Ratchet files committed and enforced. |

**Status:** Phases 1–2 and 4 are substantially landed — the documented bugs
B1–B22 are fixed/mitigated/won't-fix/documented-limitation (`docs/ANALYSIS.md` §1.5; the
B19 `if`-guarded residual, #108, excepted) and their tests are
regression guards, and the lint/coverage ratchets are implemented
(`tests/ci_lint.m`, `tests/ci_coverage.m`). Phase 2's exit criterion ("no
remaining `KnownIssue` tags for fixed bugs") is met except for the self-healing
B7–B10 cases in `IShapeMatrixTest`, whose tag removal is a verified-cleanup
follow-up.

### 3.5 Out of scope (explicitly)

- Performance benchmarking of generated code (worth a later, separate
  workflow with stored baselines; too noisy for gating now).
- Windows/macOS runners — the toolbox is OS-agnostic MATLAB code; a single
  Linux runner suffices until an OS-specific issue appears (the historical
  filesep issues are covered by tests running through `fullfile`).
- Testing the vectorized (GPOPS-II) mode beyond what the examples cover.

### 3.6 Coverage floor (V&V release gate)

Two coverage mechanisms, deliberately separate, for two purposes:

- **PR-gate ratchet — `tests/ci_coverage.m`** (Phase 4). Runs the fast suites
  (unit + integration) on base MATLAB, reports a *single aggregate* line rate
  over `lib/ + util/ + embedding/`, and fails if it drops more than 0.5 pp
  below `tests/coverage_baseline.txt`. Cheap, runs on every PR; catches gross
  regressions early. Left unchanged.

- **Release floor — `tests/ci_coverage_folders.m`** (ADR-0032, the
  V&V-for-release gate). Runs the **full** deterministic suite
  (unit + integration + system + montecarlo) in the `extended.yml`
  `full-products` job — the only job with the licensed products (Optimization
  Toolbox, MATLAB Coder) and the system/montecarlo runtime the PR gate omits —
  and enforces a **per-folder no-regression ratchet**
  (`tests/coverage_baseline_folders.txt`). The folders separate the
  **derivative-correctness path** (`lib/@cada`, `lib/@cadastruct`,
  `lib/cadaUtils`, `lib` orchestration — where a *wrong* derivative can
  originate) from the downstream emitter (`util`, `embedding`), so a regression
  on the correctness path can never be masked by a rise elsewhere. Enforced
  post-merge, not on the PR, so the gate sees the real (full-suite,
  licensed-product) numbers while the PR gate stays fast.

The correctness-path buckets start baselined at their *current* (low) levels —
the ratchet only forbids backsliding. Their targets are **raised as the value
oracles land** (#38 FD-Hessian oracle, #103 option×operation oracle matrix),
driven by the shipped-surface overload inventory
(`docs/vv/cada-surface-inventory.md`), which classifies every `@cada` /
`@cadastruct` overload as supported / guarded-unsupported / dead so the floor's
denominator is the *shipped* surface, not raw lines. Coverage is **necessary,
not sufficient**: a covered line can still return a wrong value, which is why
this floor is a ratchet under the value oracles, not a correctness claim on its
own. Cross-validation of the derivatives themselves is REQ-T-09 (TS-S-04).

**Measured cost.** The floor is a deliberate second, instrumented pass over the
full suite, and its cost is now measured, not assumed: on the first post-merge
run the coverage step took **~19 min** on its own — longer than the job's
integration + system + Monte-Carlo steps *combined* (~17 min) — taking the
`full-products` job from its historical **3–11 min to ~37 min**. That is the
price of re-running the whole suite (unit + integration + system + montecarlo)
under coverage instrumentation rather than reusing the earlier steps'
execution. It is affordable *because* the job is post-merge (per-merge, not
per-PR) — the fast PR gate is untouched. If that ~37 min becomes a problem, the
lever is to measure coverage from the existing `run-tests` steps'
`code-coverage-cobertura` output (as `ci.yml` does) and merge the per-suite
Cobertura reports, instead of a separate instrumented re-run — deferred as
premature until the cost actually bites.
