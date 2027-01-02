import LeanPoo.Quint.Runner

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Shared target builder for Kontinuum's modular `LeanPoo.Quint` family registries.
-/

namespace Kontinuum.QuintProjection

open LeanPoo.Quint

def mkTarget (relPath moduleName : String) (art : Unit → QntArtifact)
    (maxSteps : Nat := 10) (supportsTlc : Bool := false) : LazyVerifyTarget where
  relPath := relPath
  moduleName := moduleName
  maxSteps := maxSteps
  supportsTlc := supportsTlc
  artifact := Thunk.mk art

end Kontinuum.QuintProjection
