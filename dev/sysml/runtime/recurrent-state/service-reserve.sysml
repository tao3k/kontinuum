// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ServicePageReserve {
    private import ScalarValues::*;

    calc def PagesForInputs {
        in length : Integer;
        in width : Integer;
        return : Integer;
        if length <= 0 or width <= 0 ? 0 else 1 + PagesForInputs(length-width,width)
    }
    item def SuffixReservation {
        doc /* Ring-fenced distinct slabs in one compatible dense KV arena. otherMax excludes the two base mappings. cowMax charges additional live copies, including retained old versions. Writable tails, slot capacity and the lease lifetime are checked before admission. */
        attribute width : Integer;
        attribute aStart : Integer;
        attribute bStart : Integer;
        attribute suffixInputs : Integer;
        attribute arenaPages : Integer;
        attribute otherMax : Integer;
        attribute cowMax : Integer;
        assert constraint { width >= 2 and aStart >= 0 and bStart >= 0 and suffixInputs > 0 and
            arenaPages >= 0 and otherMax >= 0 and cowMax >= 0 }
    }
    calc def RequiredPages {
        in item reserve : SuffixReservation;
        in writtenB : Integer;
        in otherPages : Integer;
        in copyPages : Integer;
        return : Integer;
        otherPages + copyPages + PagesForInputs(reserve.aStart+reserve.suffixInputs,reserve.width)
            + PagesForInputs(reserve.bStart+writtenB+1,reserve.width)
    }
}
