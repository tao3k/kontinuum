import LeanPoo.Quint.Emit
import QuintProjection.UnifiedAtomicIcsSpec
import QuintProjection.GlobalSpinlockFreeLeaseSpec
import QuintProjection.ZeroWindLeaseHttpTiersSpec
import QuintProjection.IcsLiteratureCounterattackSpec
import QuintProjection.IcsAdversarialFalsificationsSpec

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Single-Source-of-Truth `LeanPoo.Quint` Batch Artifact Driver for Kontinuum.
Supports `--list`, `--emit [rootDir]`, `--check [rootDir]`, and `--print <relPath>`
via `LeanPoo.Quint.runCli`.
-/

namespace Kontinuum.QuintProjection

open LeanPoo.Quint

def allArtifacts : List QntArtifact :=
  [ UnifiedAtomicIcs.artifact,
    GlobalSpinlockFreeLease.artifact,
    ZeroWindLeaseHttpTiers.artifact,
    IcsLiteratureCounterattack.artifact,
    IcsAdversarialFalsifications.artifact ]

end Kontinuum.QuintProjection

def main (args : List String) : IO UInt32 :=
  LeanPoo.Quint.runCli Kontinuum.QuintProjection.allArtifacts args
