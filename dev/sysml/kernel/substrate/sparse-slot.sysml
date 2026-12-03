// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package SparseSlot {
    private import ScalarValues::*;
    private import MetalRetirement::AcceptMetalRetirement;

    calc def WordStores {
        doc /* One independently owned uint32 of the count or ID MTLBuffer. Knowledge binds the physical allocation and address and accounts for every write through abort or fallback. Requalify the requested value on the current semantic scope before using this calculation. */
        in expected : Integer; in recorded : Integer; in known : Boolean;
        in allocationId : Integer; in recordedAllocation : Integer; return : Integer;
        if known and allocationId == recordedAllocation and recorded == expected ? 0 else 1
    }
    calc def RowFits {
        doc /* Validate actual byte lengths before encoding the existing fixed-stride lookup. Source IDs are canonical, complete and in the loaded output domain. All other operands and the sparse binary need their normal qualification. */
        in ordinal : Integer; in rows : Integer; in count : Integer; in stride : Integer;
        in idBytes : Integer; in countBytes : Integer; return : Boolean;
        ordinal >= 0 and ordinal < rows and rows <= 4294967295 and count > 0 and count <= stride and
            stride == 2048 and (ordinal*stride+count)*4 <= idBytes and (ordinal+1)*4 <= countBytes
    }
    calc def MayRepair {
        doc /* The native owner serializes the write with submit and retains the exclusive preparation turn. Every physical store updates or invalidates its evidence, including a partially failed preparation. */
        in expectedTurn : Integer; in heldTurn : Integer; in cpuExclusive : Boolean; in qualifiedScope : Boolean;
        in sameResourceRange : Boolean; in previousGpuRetired : Boolean; return : Boolean;
        expectedTurn == heldTurn and cpuExclusive and qualifiedScope and sameResourceRange and previousGpuRetired
    }
    calc def MayRecycle {
        in noticeQueue : Integer; in noticeSlot : Integer; in noticeEpoch : Integer;
        in liveQueue : Integer; in liveSlot : Integer; in liveEpoch : Integer;
        in deviceTerminal : Boolean; in firstRetirement : Boolean; in fifoHead : Boolean;
        return : Boolean;
        fifoHead and AcceptMetalRetirement(noticeQueue,noticeSlot,noticeEpoch,liveQueue,liveSlot,liveEpoch,deviceTerminal,firstRetirement)
    }
}
