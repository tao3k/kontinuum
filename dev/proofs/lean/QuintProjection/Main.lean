import LeanPoo.Quint.Emit
import LeanPoo.Quint.Runner
import QuintProjection.IcsRegistry
import QuintProjection.CoreFamiliesRegistry
import QuintProjection.EmmuAndSecurityRegistry
import QuintProjection.PersistentCpsMimoRegistry

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Single-Source-of-Truth `LeanPoo.Quint` Lazy Artifact & Verification Driver for
Kontinuum, composed cleanly from domain family registries:
- `--list [--only <substr>]`: list managed `.qnt` specs without forcing thunks.
- `--emit [rootDir] [--only <substr>]`: mtime-preserving deterministic emission.
- `--check [rootDir] [--only <substr>]`: zero-byte drift verification.
- `--print <relPath|moduleName>`: print one rendered `.qnt` artifact.
- `--verify [--fast | --test | --sim | --tlc | --apalache | --mutants | --all]
  [--only <substr>] [--workers N] [--root <dir>] [--cache-dir <dir>]`:
  parallel, content-addressed cached verification via `LeanPoo.Quint.Runner`.
-/

namespace Kontinuum.QuintProjection

open LeanPoo.Quint

def allTargets : List LazyVerifyTarget :=
  IcsRegistry.targets ++
  CoreFamiliesRegistry.targets ++
  EmmuAndSecurityRegistry.targets ++
  PersistentCpsMimoRegistry.targets

def allLazyArtifacts : List LazyQntArtifact :=
  allTargets.map fun t =>
    { relPath := t.relPath
      moduleName := t.moduleName
      artifact := t.artifact }

end Kontinuum.QuintProjection

def main (args : List String) : IO UInt32 :=
  match args with
  | "--verify" :: rest =>
      LeanPoo.Quint.runVerifyCli Kontinuum.QuintProjection.allTargets rest
  | _ =>
      LeanPoo.Quint.runLazyCli Kontinuum.QuintProjection.allLazyArtifacts args
