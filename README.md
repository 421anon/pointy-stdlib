# pointy-stdlib

Nix flake library that turns a user repository into the flake outputs that [Pointy Notebook](https://github.com/421anon/pointy) consumes.

A user repository holds `pointy.nix` beside its `flake.nix`. The `flake.nix` passes its inputs through:

```nix
inputs@{ pointy-stdlib, ... }:
pointy-stdlib.lib.mkFlake { inherit inputs; }
```

`pointy.nix` is imported from the repository's global source copy and returns the two things the library cannot decide:

```nix
{ inputs, ... }:
{
  pkgs = inputs.nixpkgs.legacyPackages.x86_64-linux;
  program.name = "example";
}
```

In this mode each template declares its own interface, for example:

```nix
contract = {
  name = "Report";
  interface = p: self: with p; struct {
    params = [ (param "input" (fulfill self.Dataset)) (param "limit" Nat) ];
    result = directory [ (bind "report" "/report.csv") ];
    where = { report, limit, ... }: le (size report) limit;
  };
};
```

`p` is the Pointy Nix language and `self` references the assembled program,
including interfaces from other templates. `program.declarations` (shared)
and `contract.declarations` (template-specific) are optional `p: self: [ ... ]`
functions returning imports and named declarations. Template filenames
determine declaration order, not interface names. For a file-based program,
set `source = ./main.pointy;` instead of `program` and use the declared
interface name as `contract.interface`.

`mkFlake` copies `flake.nix`, `pointy.nix`, `templates/`, `packages/` and `main.pointy` into one store path — the global source — and imports `pointy.nix` from that copy, so every relative path a repository configures resolves inside it. The step definitions (`steps/`), the projects, the presets and the step source directories are read from the repository itself, one store path per step.

A repository that needs flake-parts configuration of its own passes it as `modules`, where the loaded `pointy.nix` result is available as `pointyRepo.cfg`:

```nix
inputs@{ pointy-stdlib, ... }:
pointy-stdlib.lib.mkFlake {
  inherit inputs;
  modules = [ { perSystem = { ... }: { packages.example = pointyRepo.cfg.pkgs.hello; }; } ];
}
```

The language integration is this stdlib's own opinion: this flake's `pointy-lang` input, the extension set that language ships (`pointyExtensions.<system>`, enrolled at the language's import paths), and the one system `mkFlake` fixes.

One `nixpkgs`, and the compiler owns the choice: this flake's `nixpkgs` follows `pointy-lang/nixpkgs`, so the compiler is built with the rev the language's own lock tests against. A host that wants the library and its raw steps on its own nixpkgs sets `pointy-stdlib.inputs.nixpkgs.follows = "nixpkgs"` (the compiler keeps the language's pin unless the host also follows into `pointy-lang`).

The argument-schema document is built from `source` with the compiler and read back through `readSchema`, which validates its format and version before any interface is used; an invalid source fails evaluation with the compiler's own located diagnostic. Every interface names its canonical output type expression and every parameter carries one recursive `shape`, whose leaves are either wire data or an artifact (`subject`) position — a producer parameter is a `subject` leaf, and an ordered family of producers is an array of `subject` leaves — so no data type's identity reaches the host vocabulary. A subject leaf also carries the type expression it stands for and `accepts`: every interface in the program whose output meets that type, each with the verdict unification produced (`subsumed`, or `residual` for the part that only a build-time certificate can discharge). `templateMeta` merges the document with the host's `bindings`, and `evalSteps` builds the raw steps against its parameter table.

## The step input boundary

A step is evaluated against its own path, the global source path, and the store paths of its producers' step files. Each step file is imported from its own single-file copy, named `step.nix`, and its source directory is copied on its own, named `srcFiles`, so a step file that reads a sibling or a parent directory fails evaluation instead of picking up content no key accounts for, and two steps with identical files share one copy path. A step reaches another step only through a producer its own definition names, so its derivation depends on its producer closure and nothing else, and a producer that names no step file fails rather than evaluating an unrelated step. Every step derivation is evaluated once and shared by the steps that name it; a certificate's applications are those of the step's own producer closure.

`#pointy.steps.<id>.key` is the content address of exactly those inputs: the Nix version, the repository's `flake.lock`, the global source path, the step file path, the step's source directory, and the keys of the producers the step's own definition names, with an absent step recorded as absent. A template, a package, `main.pointy`, `flake.nix` or `flake.lock` change moves the global source path or the lock hash, so it moves every key; a step file or source directory change moves that step's key and the keys of the steps whose closures reach it. A step whose own file fails to import has no key: forcing the attribute raises the import's own error, which the notebook backend reports for that step.

A step says what it cannot evaluate: a missing template, a missing producer, or a definition without a type or arguments raises the library's own located error, which the notebook backend reports for that step. A read that leaves the step's own paths is a pure-evaluation error that ends the enclosing evaluation instead.

## Flake outputs

- `#pointy.schemaVersion` — `1`, the version of the output shape above. A repository whose lock predates it publishes no `schemaVersion`, no `steps.<id>.key` and no `steps.<id>.srcFiles`; the notebook backend detects the missing attribute and evaluates that repository the way it did before this version.
- `#pointy.agentSchema` — the same Markdown as [`agent-schema.md`](agent-schema.md): the embedded agent's reference for the editable step and project shapes, dependency references, apply behavior, and the complete output list. It is not read by the notebook backend.
- `#pointy.stepConfig` — the notebook's form document (`{ version = 4; templates = …; }`): every parameter becomes a field carrying the core's own facts (order, name, `required`, `default`) plus one control (`widget`) and one value shape (`shape`), so the notebook renders forms without per-template code. The core owns names, order, shapes, defaults and requiredness; bindings own widgets, labels and `quickCreate`. A subject shape carries `accepts` and `proven` — the step types whose interfaces the core's unification admits, and the subsumed subset it proves outright — so a producer dropdown offers exactly what meets the consumer's parameter. A template declares only what differs; the widget vocabulary is closed (`text`, `textarea`, `code`, `command`, `number`, `checkbox`, `select`, `tokens`, `list`, `step`, `steps`, `record`, `datetime`) and evaluation fails on a binding that names no core parameter, a presentation override the shape cannot express, an unknown widget, or a widget missing its parameter. `nix eval --json '.#pointy.stepConfig'` yields the document the backend serves.
- `#pointy.steps.<id>` — the step derivation (`outPath`, `drvPath`, `meta.pointy`) carrying its own facts: `def` (the step's record, with its integer `id`), `key` (the step's input address), `dependencies` (the transitive upstream step ids), `srcFiles` where the build links a directory in (template kind `derivation` with `withSrcFiles`, and `srcFiles/<id>` present) — the `srcFiles`-named store copy of that directory, the same path the unpack phase links — and `certificate`.
- `#pointy.steps.<id>.certificate` — the step's certificate, defined lazily for every step: `{ model, facts, certificate }`, built from the applications of the step's own producer closure, with `output = steps.<id>` (the raw step) and the certificates of the step's producers as `parents`. The certificate keys applications by content, never by step id: the certified application's key is the sha256 of the step's output path together with its application, whose every producer reference is the producer's own key, and the applications document and the `parents` keys all carry those keys — so two steps with identical definitions and identical producers reach one `pointy-certificate` derivation and share one certificate at one store path. An argument spelled out at its declared default is left out of the application, so a step that writes `extraArgs = "";` and one that omits it certify alike. The `certificate` derivation has two outputs: `out` is the canonical certificate, `target` the target descriptor of that same run (the path `pointy verify --against` replays against, with `--certificate-drv` naming the derivation). The certificate checks the step's own output against its interface's declared output type and discharges its incoming residuals against its producers' certificates, recording the evidence scans it read (the first scan is the output observation); the selected `|` branch per join-typed parameter is recomputed on replay and published by the exports projection; a step's certificate succeeding means its output and its whole upstream closure are certified. A step whose `outPath` does not evaluate carries no certificate: forcing the attribute throws, so `builtins.tryEval` catches it. The schema document is read at evaluation; forcing those exports is the flow's other import-from-derivation.
- `#pointy.projects.<pid>` — the project record of `projects/<pid>.nix` (`name`, `preset`, `templates`, `children`, `validationErrors`, `id`), so the notebook resolves one project per evaluation; `projects/0.nix` is the root project. `children` keeps the file's order of tagged entries, each carrying how that child shows in this project: `{ step = { id; hidden; sortKey; }; }` gains the step's `def`, and `{ project = { id; hidden; sortKey; }; }` stays a reference the library never follows, so a project may sit under several parents. An entry whose id has no `steps/<id>.nix` or `projects/<id>.nix` is dropped and reported in `validationErrors`.
- `#pointy.root` — the folder tree, one node per project record starting at the root project `0`: `pointy.root.steps.<id>` holds each step that is a direct child of the root folder, and `pointy.root.<pid>` each child folder, recursively. Every node's `steps.<id>` is exactly `#pointy.steps.<id>` plus `turtle` and `fileTurtle`. `turtle` is the RDF Turtle document of the step's artifact permalink `/artifact/<folder ids>/<id>/<commit>`, which names the step's output at that commit as a `prov:Collection` and a `pointy:Step`, carrying the step's name, its template, `prov:wasDerivedFrom` to the upstream outputs and its `about` links. Activities and store paths are left out: a pure build has no time, and a store path only means something on the host that built it. The document starts at the requested artifact and follows its direct subject parameters to the upstream artifacts, resolving each reference to the folder it records or, when that path is stale, to the step's canonical folder; every IRI carries the flake's own commit (`self.rev`), and a flake without one throws `pointy: linked data needs a committed revision`. `fileTurtle { path; query; }` is the document of one file in that output, `/artifact/<folder ids>/<id>/<commit>?path=<query>`: a `prov:Entity` labelled with the file name, which the output lists with `prov:hadMember`, followed by the same upstream artifacts. `path` is the file's path inside the output and `query` its `encodeURIComponent` form; any other character in `query` throws. Neither document reads the store, so a file's document does not depend on whether the output is built.
- `#pointy.staleDependencies` — every dependency reference that records a `path`, sorted by dependent step id: `{ step = <dependent id>; dependency = <reference as written>; }`. A reference is stale when the folder at its `path` does not hold step N as a direct child at this commit, either because the folder path does not resolve or because the step is not linked there; a stale reference evaluates exactly like `{ step = N; }`, and each stale reference appends an `info` notice to `#pointy.steps.<dependent>.meta.pointy.notices` with the folder names and the fallback.
- `#pointy.presets` — the project presets.
- `#pointy.autocomplete` — the template autocomplete hooks.
- `#checks.<system>.pointy-applications` — `pointy check --applications` over every step record: interface from the template contract, arguments with producers in the acquisition envelope, optional `refine` per step. It fails on a `Bottom` edge, never on a residual.

A dependency reference inside a step's arguments is `{ step = N; }` or `{ path = [ P Q ]; step = N; }`, where `path` lists the folder ids from the root folder's child down to the folder that holds step N; the root project `0` never appears, and the empty path is not written. Builds ignore `path` — only `.step` reaches the derivation, so keys, outputs and certificates do not move when it changes — but the notebook records the path and keeps it current as folders and steps move, so a commit-addressed permalink can say where a step sat when it was produced. `pointy.root.<folder ids>.steps.<id>.turtle` is absent for a path that does not hold that step, and a reference whose folder no longer holds its step falls back to the step's canonical folder: the first folder holding it in depth-first order from project `0`, visiting entries by `sortKey` with unkeyed entries last.

The notebook backend reads each attribute above except `pointy.agentSchema`, and the flake publishes exactly these.

Records and every host-side argument map are keyed by the core schema's `parameter` name. Templates declare `contract.interface` plus presentation `bindings`; `compile` receives the resolved args. A binding nests one level per shape layer: a list's knobs live under `list`, a record's under `record` (its fields under `record.fields.<name>`), and `quickCreate` sits on the subject leaf itself. A step record may carry a top-level `refine = "<type expression>"`; it is part of the step's declared output type for applications and certificates, and never reaches the step derivation.

The step envelope is the library's, not the template's: `compile { lib, pkgs, pointyLib }` returns `{ build = { args, public }: { name?; version?; env?; mkDerivation; }; }`, and `evalSteps` supplies the `pname` (the step's type unless the template names one), `version = "1"`, the `trotterPackage` marker and the metadata every step carries (`meta.pointy.id`/`type`/`requirements`/`args`). A template declares only what makes it different: `requirements` as an attrset — or a function of the resolved args — merged over `{ ram = "1G"; cpu = 1; ior = "0"; iow = "0"; }`, and `extras = "csv"` or `"fastq"` to have the matching artifact scan attached to its metadata. `nixDepPkgs` resolves `nixDeps` names against the one `pkgs`; `stepLinkCommands` links step dependencies into a build directory under their step ids.

`pointy-stdlib.lib` is the host-facing surface: `mkFlake`, `loadDir`, `csvExtras`, `fastqExtras`, `nixDepPkgs`, `stepLinkCommands`.

See [Setting Up the User Repository](https://github.com/421anon/pointy-demo/blob/main/docs/pages/user-repo-setup.md) for a minimal repository and template examples.
