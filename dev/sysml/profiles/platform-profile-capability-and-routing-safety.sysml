// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumPlatformProfileCapabilitySafety {
  private import ScalarValues::*;

  part def PlatformProfileCapabilityEngine {
    attribute sourceModule : String = "profiles/platforms/funcs.ss";
    attribute validationCacheLimit : Integer = 256;
    attribute enforceHardwareCeilings : Boolean = true;
    attribute rejectMalformedOverlays : Boolean = true;
    attribute atomicCasRegistry : Boolean = true;
  }

  requirement def PlatformProfileCapabilitySafetyReq {
    doc /* Machine profile validation, hardware-admissible op filtering, wait-free
           CAS registry publication, and 3-tier dynamic overlay loading must fail
           closed on malformed overlays, non-object mixins, and SRAM/MMA breaches. */
  }
}
