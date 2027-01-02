import LeanPoo.Quint.Emit
import LeanPoo.Quint.Policy
import QuintProjection.IcsRegistry
import QuintProjection.CoreFamiliesRegistry
import QuintProjection.EmmuAndSecurityRegistry
import QuintProjection.PersistentCpsMimoRegistry

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Single-Source-of-Truth `LeanPoo.Quint` Lazy Artifact & Policy-Driven
Verification Driver for Kontinuum, composed cleanly from domain family
registries:
- `--list [--only <substr>]`: list managed `.qnt` specs without forcing thunks.
- `--emit [rootDir] [--only <substr>]`: mtime-preserving deterministic emission.
- `--check [rootDir] [--only <substr>]`: zero-byte drift verification.
- `--print <relPath|moduleName>`: print one rendered `.qnt` artifact.
- `--verify | --quint-policy [--policy <path.json>] [--profile <name>]
  [--overlay <path.json>...] [--overlay-json <json>...] [--only <substr>]
  [--workers N] [--root <dir>] [--dump-policy] [--report-json <path>]`:
  parallel, content-addressed cached verification via `LeanPoo.Quint.Policy`.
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
      LeanPoo.Quint.runPolicyVerifyCli Kontinuum.QuintProjection.allTargets
        (some "dev/proofs/quint/quint-policy.json") rest
  | "--quint-policy" :: rest =>
      LeanPoo.Quint.runPolicyVerifyCli Kontinuum.QuintProjection.allTargets
        (some "dev/proofs/quint/quint-policy.json") rest
  | _ =>
      LeanPoo.Quint.runLazyCli Kontinuum.QuintProjection.allLazyArtifacts args
