// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ServicePageReserve {
    private import ScalarValues::*;

    calc def ActiveWeightUpper {
        doc /* Page counts refer to one complete backing inventory and one use
           epoch. Exclude only distinct, certified cold pages. Pass the total
           universe as residentUpper when residency has not been probed. */
        in mapped : Integer; in cold : Integer; in residentUpper : Integer;
        return : Integer;
        if mapped<0 or cold<0 or cold>mapped or residentUpper<0 or residentUpper>mapped ? -1
        else if residentUpper<mapped-cold ? residentUpper else mapped-cold
    }
    calc def SettledPressureBand {
        doc /* Known and possible are lower and upper bounds in the same
           accounting units. Return -1 while another observation is needed. */
        in known : Integer; in possible : Integer;
        in soft : Integer; in hard : Integer; in critical : Integer; return : Integer;
        if known<0 or possible<known or soft<=0 or hard<soft or critical<hard ? -1
        else if known>=critical ? 3 else if possible>=critical ? -1
        else if known>=hard ? 2 else if possible>=hard ? -1
        else if known>=soft ? 1 else if possible>=soft ? -1 else 0
    }
    calc def FirstCertifiedTail {
        doc /* The layout owner counts each eligible backing page once, at
           the first tail depth covering every owner. The batch owner validates
           the current hold and provider range generations at admission. */
        in current : Boolean; in need : Integer; in cap : Integer; in depth : Integer;
        in priorCredit : Integer; in credit : Integer; return : Boolean;
        current and need>=0 and depth>=0 and depth<=cap and priorCredit>=0 and
            credit>=priorCredit and credit>=need and
            (if depth==0 ? need==0 and credit==0 else priorCredit<need)
    }
    calc def TailSizingDecisions {
        return : Boolean;
        FirstCertifiedTail(true,1761,28,20,1710,1800) and
            not FirstCertifiedTail(true,1761,28,24,2070,2160) and
            not FirstCertifiedTail(true,1761,28,28,1665,1740) and
            FirstCertifiedTail(true,1740,28,28,1665,1740) and
            FirstCertifiedTail(true,0,28,0,0,0) and
            not FirstCertifiedTail(false,1761,28,20,1710,1800)
    }
    calc def WeightProbeDecisions {
        return : Boolean;
        TailSizingDecisions() and 220+ActiveWeightUpper(5070,1300,5070)+525<4516 and
        220+ActiveWeightUpper(5070,1300,5070)+526==4516 and
        220+ActiveWeightUpper(5070,300,4350)>=4516 and
        ActiveWeightUpper(5070,5071,1)==-1 and
        SettledPressureBand(220,3990,3687,4240,4516)==-1 and
        SettledPressureBand(3687,3990,3687,4240,4516)==1
    }

    calc def MayResumeDeviceImage {
        doc /* The checkpoint includes all required state. A device X image
           may replace a host save/load only if its physical backing remains
           isolated through the consumer, the binding and fence match, and
           the hold fits the peak budget. Resolve aliases to physical backing:
           a write starting at 8 intersects the two-byte image [7,9).
           Distinct view starts do not establish isolation. */
        in sameDeviceAndKey : Boolean; in completeState : Boolean;
        in producerOrdered : Boolean; in isolatedThroughRead : Boolean;
        in fitsBudget : Boolean; return : Boolean;
        sameDeviceAndKey and completeState and producerOrdered and isolatedThroughRead and fitsBudget
    }

    calc def ColdWindowPeak {
        doc /* Exclusive physical pages above the fixed hot set. Bound the
           residual first window throughout the interval when new pages arrive.
           A sample taken only when the second window is full can miss a transient peak.
           For robust admission, evaluate every legal cut at the smaller of
           its first window and its certified outstanding-page cap. Select the
           least resulting peak. An unknown cap permits the entire first window. */
        in firstPages : Integer; in secondPages : Integer; in retained : Integer;
        return : Integer;
        if firstPages<0 or secondPages<0 or retained<0 or retained>firstPages ? -1
        else if firstPages>secondPages+retained ? firstPages else secondPages+retained
    }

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
