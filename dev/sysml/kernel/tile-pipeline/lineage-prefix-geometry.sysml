// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package LineagePrefixGeometry {
    private import ScalarValues::*;
    calc def MayReuseLineageGeometry {
        doc /* Immutable raw page identities and positions under the original
           command. Keep the native row tie-break and bounds at the first
           negative page. Per-layer policy, numerical mode, offset, buffers
           and metrics are resolved for every dispatch. */
        in sameCommand : Boolean; in pinnedRowsAndPages : Boolean; in sameFullBlockBounds : Boolean;
        in sameOrderingAndGeometry : Boolean; return : Boolean;
        sameCommand and pinnedRowsAndPages and sameFullBlockBounds and sameOrderingAndGeometry
    }
    calc def SharedGeometryAudit {
        return : Boolean;
        MayReuseLineageGeometry(true,true,true,true) and not MayReuseLineageGeometry(false,true,true,true) and
          not MayReuseLineageGeometry(true,true,false,true) and not MayReuseLineageGeometry(true,false,true,true)
    }
    calc def SameCommandImage {
        doc /* Compare both full kont_exec_ticket_t values. The image binds
           original row IDs, held page table and positions, maximum blocks,
           page size and query multiplier. Its identity is immutable and
           cannot be recycled while the command plan is addressable. */
        in backend : Integer; in slot : Integer; in queue : Integer; in epoch : Integer; in plan : Integer;
        in liveBackend : Integer; in liveSlot : Integer; in liveQueue : Integer; in liveEpoch : Integer;
        in livePlan : Integer; in image : Integer; in liveImage : Integer; in held : Boolean;
        return : Boolean;
        held and slot>=0 and backend==liveBackend and slot==liveSlot and queue==liveQueue and
          epoch==liveEpoch and plan==livePlan and image==liveImage
    }
    calc def RowWithinSuperTail {
        doc /* At most 32 private tiles, inclusive of the current 16-token tile.
           Equivalent to the native integer shifts for admitted D256 page sizes. */
        in tpb : Integer; in sharedBlocks : Integer; in pos : Integer; return : Boolean;
        tpb>=16 and tpb%16==0 and sharedBlocks>=0 and pos>=0 and pos<sharedBlocks*tpb+512
    }
    calc def MayEncodeSuper32 {
        doc /* Evaluated per launch after the common geometry gate. On failure
           try the native LIN4 descriptors if eligible, then delegate. Pipeline
           availability, numerical policy, override and bindings belong to this layer. */
        in commonGate : Boolean; in fastAndSelected : Boolean; in superPipelines : Boolean;
        in tiles : Integer; in maxPrivateTiles : Integer; return : Boolean;
        commonGate and fastAndSelected and superPipelines and tiles>0 and tiles<=256 and
          maxPrivateTiles>=0 and maxPrivateTiles<=32
    }
    calc def CommandDispatchAudit {
        return : Boolean;
        SameCommandImage(1,0,9,41,4,1,0,9,41,4,1,1,true) and
          not SameCommandImage(1,0,9,41,4,1,0,9,42,4,1,1,true) and
          not SameCommandImage(1,0,9,41,4,1,0,9,41,5,1,1,true) and
          not SameCommandImage(1,0,9,41,4,1,0,9,41,4,1,2,true) and
          RowWithinSuperTail(64,8,1023) and not RowWithinSuperTail(64,8,1024) and
          MayEncodeSuper32(true,true,true,3,32) and not MayEncodeSuper32(true,true,true,3,33) and
          not MayEncodeSuper32(true,false,true,3,32) and not MayEncodeSuper32(true,true,false,3,32)
    }
}
