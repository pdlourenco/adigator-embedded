# Changelog

All notable, user-facing changes to this ADiGator fork are recorded here. The
format follows [Keep a Changelog](https://keepachangelog.com/), and the project
follows [semantic versioning](https://semver.org/).

This is the **GMV embedded fork** of ADiGator, built on upstream ADiGator 1.x by
Matthew J. Weinstein and Anil V. Rao and distributed under the GNU GPL v3. The
version numbering restarts at 2.0 to reflect the accumulated new capability (see
below); it is not a patch of upstream 1.x.

## [Unreleased]

<!-- Add user-facing changes here as they land. At release time, the release
     workflow (.github/workflows/release.yml) requires this section to be empty
     and the new version to have its own dated section below. -->

This will be the fork's **first release**. Everything below is new relative to the
upstream 1.x baseline; the core source-transformation differentiation algorithm is
unchanged. **`Fixed` entries describe corrections made during development against
pre-release behaviour** — there is no released baseline to have broken, so they
matter only if you have been tracking `master`.

> **Not released yet — and 2.0 never was.** An earlier `## [2.0] — 2026-07-26`
> heading was written before any tag existed, and the work continued past it: the
> repository has never been tagged, so there is no 2.0 to compare against and no
> released baseline. Its entries and everything since are consolidated here, and
> become the dated 2.0 section when the tag actually lands. Nothing is renumbered
> — 2.0 is still the target version, and `adigator.m` already reports it.
>
> *When the release section is cut: delete this note, past-tense the paragraph
> above, and move the maintainer comment at the top of this section back up
> into the new empty `[Unreleased]`. `extract` publishes everything here
> verbatim as the release body — blockquotes, prose and HTML comments alike;
> it strips only link definitions. See `docs/CONTRIBUTING.md` §"Cutting a
> release".*

### Added

- **`adigatorCoderConfig` — the Embedded Coder configuration this project
  generates for.** Returns a `coder.EmbeddedCodeConfig` that forbids dynamic
  memory allocation (no `malloc`, as an embedded target requires) and pins a
  portable C profile: C99, no code-replacement library, non-finite support on.
  Hand it to `codegen` to build a generated derivative the same way this
  project's own codegen tests and benchmarks do:

  ```matlab
  cfg = adigatorCoderConfig();                     % or ('GenCodeOnly', true)
  codegen('myfun_Grd', '-config', cfg, '-args', {zeros(n,1)});
  ```

  Note that code generation succeeding is **necessary but not sufficient** for
  embeddability: it rejects *unbounded* sizes, but a bounded-but-large
  derivative can still overflow a small stack. See ADR-0033.

- **Embeddable derivative files + MATLAB Coder / Embedded Coder codegen.** A new
  `embed_mode` option produces derivative files that code-generate to embedded C:
  - `'i'` (inline, the default for `adigatorGenDerFile_embedded`) — a single,
    fully self-contained file with the static index data inlined as source: no
    `global` variables, no runtime `load`, no `.mat`. This is the embeddable form.
  - `'c'` (classic) — the original three-file form (wrapper + `.mat` + derivative
    file) for interactive/host use.
- **Reverse-mode gradients and matrix-free products.** `adigatorGenRevGradFile`
  produces a reverse-mode (adjoint) gradient `<fn>_RGrd`, and `adigatorGenJtVFile`
  produces a `J'·v` (transposed-Jacobian-times-vector) product `<fn>_JtV` — both
  carrying near-zero static data for a vectorized scalar cost. Reverse gradients
  are also a first-class embeddable `DerType` through the `c`/`l`/`i` pipeline.
- **Struct and cell inputs.** The variable of differentiation may live inside a
  `struct` or `cell` input (including nested fields); the generators locate it
  and differentiate its numeric field.
- **N-D declared parameters.** Auxiliary inputs may be declared with more than two
  dimensions and sliced by loop counters, so time-`×`-actuator effectiveness
  tensors (and similar) index naturally.
- **`loopbound` — one file for a range of runtime sizes.** With
  `loopbound = 'N'`, a derivative file generated at a maximum trip count `Nmax`
  serves any runtime `n <= Nmax` (padded-program semantics): the loop prints with
  the runtime bound and an `assert(N <= Nmax)` guard, and the executed prefix
  agrees exactly with a file generated directly at `n`. Composes with nested
  runtime bounds and N-D parameters, and supports gradient, Jacobian, and
  (scalar-cost) Hessian.
- **Compressed-sparse-column output (`der_output = 'csc'`).** Returns the
  derivative's structurally-possible-nonzero vector in CSC order, with the
  constant pattern exported once as compressed-sparse-column metadata
  `output.{Jacobian|Gradient|Hessian}CSC` (`Size`/`ColPtr`/`RowIdx`/`Nnz`/
  `IndexBase`) — the single canonical sparse-pattern representation, used in both
  `matrix` and `csc` modes. A downstream (embedded) solver consumes the value
  vector and constant `ColPtr`/`RowIdx` directly, assembling — or never forming —
  the dense matrix itself. Host-only `adigatorCSCToLocs` / `adigatorCSCToSparse`
  reconstruct coordinate / MATLAB-sparse forms when needed.
- **Derivative-level selection (`der_levels`).** The Hessian file's returned
  outputs can be trimmed to a requested subset of `{Hessian, gradient, function}`.
- **`slim_embed` dead-code slicing.** Trims unread `_location`/`_size` chains and
  their index tables from the generated file, shrinking the embedded artifact.
- **Options helper (`adigatorOptions`)** covering all of the above, and derivative
  file generators (`adigatorGenJacFile`, `adigatorGenHesFile`,
  `adigatorGenDerFile_embedded`) that take the user function's own input signature.

### Changed

- **Warning and error identifiers that sat outside this toolbox's namespace,
  or inside it without an area, now take the form `adigator:<area>:<id>`.**
  If you switch one of these off with `warning('off', id)` or catch it by
  identifier, use the new one:

  | Old identifier | New identifier |
  |---|---|
  | `ADiGator:initialevalfail` (warning: the user function failed its first test evaluation) | `adigator:core:initialEvalFail` |
  | `updatestruct:typeCoercion` (warning) | `adigator:embed:typeCoercion` |
  | `structure_to_embed_mfile:io` | `adigator:embed:io` |
  | `structure_to_embed_mfile:tempNameClash` | `adigator:embed:tempNameClash` |
  | `emit_data_helper_file:unsupported` | `adigator:embed:unsupportedDataType` |
  | `adigator_patch_derivative:headerNotFound` | `adigator:embed:headerNotFound` |
  | `adigator_patch_derivative:globalNotFound` | `adigator:embed:globalNotFound` |
  | `MATLAB:chckxy:<id>`, raised by `adigatorGenInterp2pp` | `adigator:interp2pp:<id>`, same suffix |
  | `adigator:symbolicIndex` (data-dependent indexing is not supported) | `adigator:core:symbolicIndex` |
  | `adigator:generationError` (a generator stopped, e.g. its output file exists) | `adigator:core:generationError` |
  | `adigator:derOutput` (invalid `der_output`) | `adigator:derOutput:invalid` |
  | `adigator:jacOutputRemoved` (the removed `jac_output` option) | `adigator:derOutput:jacOutputRemoved` |
  | `adigator:derLevels` (invalid `der_levels`) | `adigator:derLevels:type` for a value that is not a vector of nonnegative integers, `adigator:derLevels:range` for a level above 2 — the ids the generators already raise for the same input |
  | `adigator:embedMode` (invalid `embed_mode`) | `adigator:embed:invalidMode` |

  The `adigatorGenInterp2pp` input checks are a copy of MATLAB's spline data
  checker and raised under MathWorks' `MATLAB:` namespace. They now raise under
  this toolbox's own, so a `MATLAB:chckxy:*` setting no longer reaches them.
  The nine suffixes are `XNotVector`, `XComplex`, `nan`, `NotEnoughPts`,
  `RepeatedSites`, `EndslopeNaN`, `EndslopeInf`, `NumSitesMismatchValues` and
  `IgnoreNaN`.

- **Generated files carry a proper header, and say how to reproduce
  themselves.** Every generated file now opens with a `GENERATED FILE - do not
  edit` line, the tool version, an ISO 8601 timestamp, a **generation id**, and
  the call that reconstructs it:

  ```matlab
  % myfun_Grd -- GENERATED FILE. Do not edit; regenerate instead.
  % ADiGator 2.0 (GMV embedded fork) -- generated 2026-08-04T16:35:59Z
  % Generation id: 5fa78f74d845a794  (tool version + options + source contents)
  %
  % Reconstruct with:
  %   adigatorGenJacFile('myfun', <inputs>, ...
  %       adigatorOptions('embed_mode','i','slim_embed',1))
  ```

  The id covers the tool version, the emission-affecting options, and the
  **contents** of every source that entered the transformation - so it changes
  when your function changes, and every file of one generation shares it. If a
  wrapper and its derivative file disagree, they are from different runs: the
  staleness case that bites once generated files are committed alongside
  firmware. It is not a tamper seal - it does not detect edits to the generated
  file itself, which is why the header asks you not to make them.

  Everything `adigatorOptions` defines is signed **except** an explicit
  exclusion list — `echo`, `overwrite` and `path`, which cannot change the
  artifact and would move the id for reasons invisible in the file. The
  direction matters: as an allow-list, every option added later would be
  unsigned by default and silently, which is not a hypothetical — it had
  already missed `auxdata` and `optoutput`. A test now fails if an option is
  neither signed nor deliberately excluded.

  Inline (`embed_mode='i'`) files now carry **one** header rather than one per
  joined part, so the licence and disclaimer appear once for the file instead
  of once per part.

  On size, the honest number rather than the flattering one: on
  `tests/fixtures/gen_dialect/slim1/gapfun_Grd.m` this is 141 → 140 lines
  (54 → 53 comment lines). Deduplicating the header saves roughly what the
  added provenance costs, because the single header is richer than either of
  the two it replaces. The gain is that the file now says what produced it —
  not that it got smaller.

  The header states that ADiGator is GPL v3 and its output is provided as-is.
  It makes **no claim about the licence of the generated derivative** - that
  question is real but is not this fork's alone to answer, since ADiGator is
  © Weinstein and Rao.

- **The `polydatafit` example now builds its Vandermonde matrix the embeddable
  way, and the ODE examples say what stops them being embeddable.** `fit.m` grew
  the matrix by concatenation (`V = [V, x.^count]`), which differentiates fine
  but has no compile-time size bound — so MATLAB Coder rejects *that function*,
  before any derivative exists, under the static memory allocation an embedded
  target requires. It now pre-allocates `V` and writes columns into it. The
  mathematics and the computed Jacobian are unchanged.

  If you copied that pattern: prefer indexed writes into a pre-sized array over
  growing one, for anything you intend to differentiate for an embedded target.

  `mybrussode` and `burgersfun_noloop` size their state from a runtime grid size
  `N` and now carry a note explaining the two ways to make such a function
  embeddable — pin the size at build time (`coder.Constant`), or declare a
  maximum with the `loopbound` option. `lb_alloc` gained the matching contrast:
  a runtime bound is not itself a barrier, an *undeclared* one is.

- Derivative output shapes follow a documented set of conventions (see
  `adigatorDerivativeConventions.m` and the user guide): the Jacobian is `m×n`,
  the scalar-cost gradient is a column, and the wrapper outputs use canonical
  names and order.
- The derivative-file generators require the differentiated function to return a
  **single numeric array**; a `struct`/`cell` *output* through these generators
  raises an actionable error (struct/cell *inputs* are fully supported).
- Unsupported constructs (data-dependent indexing, induced/spectral matrix norms,
  and similar) raise a clear, actionable error naming the construct and a
  supported rewrite, rather than producing an incorrect derivative.

### Fixed

- **Two MATLAB sessions can now run `adigator` at the same time, on one
  installation and from one working folder, as long as they generate different
  files.** Every call worked in one shared folder, `adigatorTempDir` inside
  the installation, and deleted it when it started and when it finished, so a
  call could delete the files of a call running in another MATLAB session and
  then fail with `Invalid file identifier` from `fprintf`. A function with
  subfunctions, when unrolled (always the case when it has no loops to roll),
  also had fixed-name scratch files (`adigatortempsubfunc<k>.m`) written into,
  and deleted from, the current folder, which two sessions there would
  overwrite. Each call now keeps all of its scratch files in its own folder
  under MATLAB's `tempdir` and removes it when it returns, so `adigator` no
  longer writes into its installation folder, which may be read-only, nor
  leaves scratch files in yours. MATLAB's `tempdir` must now be writable
  instead. If a temporary file cannot be opened anyway, the error
  (`adigator:core:tempFileOpen`) names it. A folder that cannot be created
  raises `adigator:core:tempDirCreate`, and one that cannot be removed warns
  under `adigator:core:tempDirRemove`. Those two messages now name the folder.

- **`mod` and `rem` now differentiate correctly when the divisor depends on
  the input.** With a scalar divisor that depends on the variables of
  differentiation — `mod(x, x(1) + c)` — the generated derivative dropped the
  divisor's contribution whenever the divisor was nonzero, so Jacobians — and
  the gradient and Hessian from `adigatorGenHesFile` — were silently wrong. When *only* the divisor depended on the input —
  `mod(7.3, x)`, `rem(c, x)` — generation reported success but wrote a
  derivative file that does not parse. Both now match finite differences; at a
  zero divisor, `mod`'s divisor contribution is zero, as it already was for a
  vector divisor.

- **Hessian generation no longer breaks when another toolbox defines
  `updatestruct`.** Four internal helpers had generic names
  (`updatestruct`, `error_restore_path`, `prune_adigator_mat`,
  `structure_to_embed_mfile`), so a same-named function from another toolbox
  on the path could take their place: `adigatorGenHesFile` then called the
  other toolbox's `updatestruct` and failed with that toolbox's error. They are
  now `adigatorUpdateStruct`, `adigatorErrorRestorePath`, `adigatorPruneMat`
  and `adigatorStructureToEmbedMfile`, so every function this toolbox puts on
  the path is named `adigator*` or `cada*` (apart from `startupadigator` and
  `Contents`), and a test keeps it that way. None of the four was documented
  for direct use. If you called one anyway, use the new name; their warning and
  error identifiers changed too (see `Changed`). The rename also works the
  other way: these helpers no longer shadow another toolbox's functions of the
  same name.
  Embedded data functions now name `adigatorStructureToEmbedMfile` in their
  header comment.

- **Merging a `NaN` into a double field no longer warns that its value
  changed.** `adigatorUpdateStruct` warned whenever the cast to the default's
  class changed a value, and judged that with a comparison under which `NaN`
  never equals itself. A cast that really loses the value still warns: `NaN`
  into an integer field becomes 0, and `1.5` becomes 2.

- **Generated files and error messages no longer send you to the wrong
  project.** Every generated file carried `Contact: mweinstein@ufl.edu` and
  "report to the sourceforge forums" - upstream ADiGator's support channels,
  which do not cover this fork. Two internal error messages
  (`@cada/ppval`, `@cadastruct/cadaPrintReMap`) and `help adigator` said the
  same, and those fire exactly when a user needs help. **Newly generated files
  and both error messages** now point at this repository's issues, and the
  errors gained `adigator:` identifiers so they can be caught programmatically.

  Scope, stated precisely because the natural claim would be wrong: the
  routing is fixed at the point of generation, so the 47 generated artifacts
  committed under `examples/` still carry the old contact until they are
  regenerated. Upstream is still credited, and the inherited
  `adigatorGenFiles4*` wrappers still point upstream deliberately — they are
  unmaintained here (see `Deprecated`).

- **A Hessian differentiated through a rolled loop no longer carries an O(n²)
  stack temporary.** If you wrote a scalar cost as a subscripted loop —
  `for k = 1:n, y = y + phi(x(k)); end` — the generated Hessian gathered an
  `n`-by-`n` array of doubles onto the stack inside the loop, even though the
  Hessian it returns is diagonal. At n = 64 that was **37.5 KB of stack, 63×
  what a hand-written `diag(exp(x))` needs**; it code-generated cleanly under
  Embedded Coder and would then overflow a small target at run time. The
  measured stack is now **160/352/608 B at n = 8/32/64** against 144/336/592 B
  hand-written — 1.11×/1.05×/1.03×, the same cost as writing the identical
  maths in vectorized form.

  Derivative values, shapes and the exported sparsity pattern are unchanged; the
  generated file simply stops computing entries it was already discarding, and
  its static second-derivative index tables shrink from `n²` to `n` entries.
  Nothing in your code needs to change — re-generate to pick it up. See
  ADR-0036.

- **A trip count handed to a subfunction is now guarded too.** If your function
  takes a loop bound and passes it on —

  ```matlab
  function y = main(x,N),  y = sub(x,N); end
  function y = sub(x,N),   y = 0; for k = 1:N, y = y + x(k)^2; end, end
  ```

  — the generated file was specialized to the `N` you generated at and said
  nothing about it. Calling with a **larger** `N` ran and quietly returned the
  answer for the generated size. Such files now open with `assert(N == <n>);`
  and reject the mismatch, the same way a bound used directly in the main
  function already did.

  The guard names **your** input, not the subfunction's parameter: if `main`
  takes `M` and the subfunction spells its parameter `N`, the guard is on `M`.

  It is deliberately conservative — a guard is emitted only when the bound
  reaches the subfunction as a plain variable, passed directly from your
  function, through *every* call. Passing an expression (`sub(x,N-1)`), passing
  a local, calling the same subfunction with two different bounds, or handing
  the bound on through a second subfunction all leave the file unguarded rather
  than risk an assertion that rejects correct calls. Those cases keep the
  previous behaviour.
- **A `loopbound` file that mixes a matching and a non-matching loop is now
  refused instead of quietly specialized.** If you declare `loopbound','N'` and
  the function has two loops —

  ```matlab
  for a = 1:N        % matches the declared maximum
  for b = 1:N-1      % does not
  ```

  — the second loop matched no declared bound, so it was given a *fixed* header
  inside a file whose bound is otherwise runtime. Every call below the maximum
  then ran that loop the wrong number of times and returned a wrong answer with
  no error; the file's own `assert(N <= Nmax)` is satisfied by exactly those
  calls. Generation now stops with an actionable message naming the trip count,
  the declared maximum, and three ways to resolve it.

  It refuses rather than generating something because the header that *would*
  be correct — `for b = 1:N-1`, under the assert the file already carries —
  cannot currently be expressed: loops are matched to a bound by trip-count
  value, and only `1:<name>` headers are emitted. Until bounds can be affine,
  stopping is better than emitting a file that is quietly wrong.

  Only loops in your main function whose *range mentions* a declared bound are
  affected — a deliberate fixed loop such as `for k = 1:3` is untouched, as are
  two loops that both match and a bound reached through a struct field. Note the
  check reads the loop range, so writing `M = N-1; for b = 1:M` still slips
  through; prefer spelling the bound in the range if you want it checked.

- **`loopbound` derivatives are now embeddable without a heap.** The runtime-bound
  guard (`assert(N <= Nmax);`) is emitted as the first statement of the generated
  function instead of only at the loop header. Previously the sizes that depend on
  the bound but run *before* the loop — your own `v = zeros(N,1)`, and the loop
  variable the transformation materializes — reached MATLAB Coder with no upper
  bound: with dynamic memory allocation enabled they became heap allocations, and
  with it disabled (the usual embedded setting) code generation failed with
  *"computed maximum size is not bounded"*. Derivative values are unchanged; the
  generated artifact is smaller (−224 B ROM on the `Nmax = 64` benchmark) and no
  longer requires a heap (+112 B stack). If you re-generate a `loopbound`
  derivative, expect one extra `assert` line at the top of the file.

  One behaviour change to be aware of: a guard is now emitted for **every**
  declared `loopbound` parameter, including one whose value happened to match no
  loop. Such a file previously ignored that parameter at runtime and now rejects
  values above the generation-time maximum — which is the correct reading of the
  option, but it can turn a previously-silent call into an assertion failure.

- **A derivative specialized to one trip count now says so — and stops computing
  the wrong answer when called with another.** If a loop bound names an input of
  your function (`for k = 1:N`) and you do *not* use `loopbound`, the generated
  file is specialized to the `N` you generated at. It previously accepted any
  `N`: a smaller one raised an index error, but a **larger one ran and quietly
  returned the answer for the generated size**, with an output vector of the
  requested length whose tail was never written. Such files now open with
  `assert(N == <n>);` and reject the mismatch.

  This is a **behaviour break in the correct direction**, but read it precisely:
  the guard fires whenever the bound *names* an input, which is not quite the
  same as the trip count depending on it. For `for k = 1:N` a mismatched call was
  already returning a wrong derivative and now fails instead. For a bound like
  `for k = 1:min(N,K)`, where the trip count may not actually vary with `N`, a
  call that used to be correct can now hit the assertion. If you need one file to
  serve several trip counts, that is what the `loopbound` option is for.

  The guard also makes these files code-generate with static memory allocation
  (no heap), which they previously could not. Note the check is a MATLAB-level
  precondition on the generated `.m`; generated C is fixed-size by construction,
  and `assert` does not generally survive into it with runtime checks off.

### Deprecated

- **The `adigatorGenFiles4*` solver-integration wrappers are deprecated.**
  `adigatorGenFiles4Fmincon`, `…Fminunc`, `…Fsolve`, `…Ipopt` and `…gpops2` are
  carried over from upstream ADiGator. They are now shipped for **continuity
  with the upstream repository only**: they are **not maintained**, and their
  functionality **may be reduced or removed in a future release** without a
  further deprecation period.

  Nothing changes in this release — they still work exactly as before. What
  changes is the promise: the feature gap below will not be closed.

  They emit **host-only** derivative files, so they do not support embedded code
  generation, `embed_mode`, `path`, the `csc` output form, or reverse mode. If
  you are writing new code, use the core generators — `adigatorGenJacFile`,
  `adigatorGenHesFile`, `adigatorGenDerFile_embedded` — and build the
  solver-shaped wrapper around them. If you have existing code calling the
  `Files4*` family, it keeps working, but treat it as carrying migration risk.

  The four `examples/optimization/{fmincon,fminunc,fsolve,ipopt}Ex/` examples
  demonstrate this family and are tagged deprecated for the same reason. Unlike
  every other shipped example, they are not expected to be embeddable. See
  ADR-0037.

- **`embed_mode = 'l'` (coderload).** It does not code-generate under Embedded
  Coder, and its compiled footprint converges with inline `'i'`. Prefer `'i'`;
  `'l'` is retained for now with removal planned in a later release.

### Known limitations

Each of the following is **fail-loud** (a clear, actionable error) or has a
documented workaround — none produces an incorrect derivative silently.

- **Loopbound Hessian of a vector/matrix-output function** is not yet supported;
  it fails loud with `adigator:loopbound:vectorhessian`. Scalar-output loopbound
  Hessians *are* supported (generated at `Nmax`, correct for any `n ≤ Nmax`).
- **Re-differentiating a loopbound-generated file** (e.g. taking a Hessian)
  without re-passing the `loopbound` option fails loud with
  `adigator:loopbound:rediff` — pass the option so the runtime guard is
  re-synthesized. Reverse mode does not apply to loopbound files (it needs
  unrolled loops, which `loopbound` forbids).
- **Reverse-mode adjoint of a non-scalar matrix division** (`A/B` with a
  non-scalar denominator) is not supported; it is guarded with an actionable
  error rather than returning a wrong adjoint.
- **Embedded Coder (ERT) code generation of two forms**, both of which compile
  fine under plain MATLAB Coder (`coder.config('lib')`) — the limitation is the
  stricter ERT target only:
  - the *unslimmed* inline Hessian — use the default `slim_embed = 1`, which
    ERT-codegens;
  - the *unrolled* subscripted scalar-cost derivative — use the **rolled** form
    (`unroll = 0`), the recommended form for loop-based costs, which ERT-codegens
    with a flat, `n`-independent structure.
- **`if`-guarded `while`-counter indexing**: a narrow N-D-indexing edge case
  raises a raw `MATLAB:badsubscript` instead of the actionable
  data-dependent-index error.
- **The inherited `adigatorGenFiles4{Fminunc,Fsolve,Fmincon,Ipopt,gpops2}`
  solver wrappers** are **deprecated** (see `Deprecated` above and ADR-0037):
  host-only and not at embedded feature parity (no `embed_mode`, `path`,
  `der_output='csc'`, or reverse mode). They are retained for drop-in
  compatibility with upstream ADiGator; use the core generators
  (`adigatorGenJacFile` / `adigatorGenHesFile` / `adigatorGenDerFile_embedded`)
  for embeddable derivatives.

### Attribution

Preserves the upstream copyright (© Matthew J. Weinstein and Anil V. Rao) and the
GNU GPL v3; adds the fork's contributions (© Pedro Lourenço and GMV).
