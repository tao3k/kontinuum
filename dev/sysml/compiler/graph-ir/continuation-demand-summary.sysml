// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package ContinuationDemandIR {
    private import ScalarValues::*;
    item def ExitDemand {
        doc /* Per fragment, exit, coverage query and valuation. Each bit has an
               independent finite trace witness. An opaque fragment admits
               the empty trace and a foreign read at every exit. */
        attribute mayStayCovered : Boolean;
        attribute mayReadOutside : Boolean;
    }
    calc def ProductClean {
        in headClean : Boolean; in tailClean : Boolean; return : Boolean;
        headClean and tailClean
    }
    calc def ProductEscapes {
        in headClean : Boolean; in headEscapes : Boolean;
        in tailClean : Boolean; in tailEscapes : Boolean; return : Boolean;
        (headEscapes and (tailClean or tailEscapes)) or (headClean and tailEscapes)
    }
    calc def ChoiceBit {
        doc /* Both sides of an attachment read the same frozen choice frame.
               An independent draw gets a fresh key. */
        in selected : Boolean; in yesBit : Boolean; in noBit : Boolean; return : Boolean;
        if selected ? yesBit else noBit
    }
    calc def TailEnabled {
        doc /* Ports 0, 1, 2 and 3 denote return, stop, handoff and park.
               The caller may attach to a return or its own park site. */
        in actualPort : Integer; in attachedPort : Integer;
        in parkedSite : Integer; in resumeSite : Integer; return : Boolean;
        actualPort == attachedPort and (actualPort == 0 or
            (actualPort == 3 and parkedSite == resumeSite))
    }
}
