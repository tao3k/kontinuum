// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package CaptureReplay {
    private import ScalarValues::*;

    calc def CanReplay {
        doc /* Tile pipeline seals an ordered region of admitted dispatches. The capture key binds plan, backend binary, shape regime and capture ABI. Per-replay addresses are either stable for this capture or patched through the backend's qualified binding mechanism. The original queue submission still owns its fence. */
        in recordedKey : Integer; in requestedKey : Integer;
        in kernelsQualified : Boolean; in effectsOrdered : Boolean;
        in bindingsCurrent : Boolean; in leasesHeld : Boolean;
        in inputsKnownOrDeviceProduced : Boolean; in unresolvedHostDecision : Boolean;
        return : Boolean;
        recordedKey == requestedKey and kernelsQualified and effectsOrdered and bindingsCurrent and leasesHeld and
            inputsKnownOrDeviceProduced and not unresolvedHostDecision
    }
}
