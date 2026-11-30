// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package HiddenScratch {
    private import ScalarValues::*;
    private import MetalRetirement::MetalSubmissionKey;
    private import MetalRetirement::SameMetalSubmission;

    item def DispatchBinding {
        doc /* Identity of the actual queue and bound resource. Ordinals come from the encoded command stream. trackedDirect qualifies this particular access on a tracked legacy MTLCommandQueue resource. */
        attribute queueId : Integer; attribute commitIndex : Integer; attribute passIndex : Integer; attribute callIndex : Integer;
        attribute resourceId : Integer; attribute serialPass : Boolean; attribute trackedDirect : Boolean;
    }
    calc def OrderedDispatch {
        in item a : DispatchBinding; in item b : DispatchBinding; return : Boolean;
        a.queueId == b.queueId and ((a.commitIndex == b.commitIndex and a.passIndex == b.passIndex and
            a.serialPass and b.serialPass and a.callIndex < b.callIndex) or
            (a.resourceId == b.resourceId and a.trackedDirect and b.trackedDirect and
             (a.commitIndex < b.commitIndex or (a.commitIndex == b.commitIndex and a.passIndex < b.passIndex))))
    }
    enum def AccessKind { enum load; enum store; enum unknown; }
    item def Touch { item op : DispatchBinding; attribute accessKind : AccessKind; }
    item def EncodedLifetime {
        doc /* The provider covers all conflicts. firstWriter can belong to the first layer of the command and precede the final hidden producer. The selected sparse path has one consuming dispatch. */
        item firstWriter : DispatchBinding; item producer : DispatchBinding; item consumer : DispatchBinding;
        item touches : Touch[0..*] ordered;
    }
    calc def CheckedLifetime {
        in item life : EncodedLifetime; return : Boolean;
        attribute n : Integer = life.touches->SequenceFunctions::size();
        if n < 2 ? false else life.touches#(1).accessKind == AccessKind::store and life.touches#(1).op == life.firstWriter and
            life.touches#(n-1).accessKind == AccessKind::store and life.touches#(n-1).op == life.producer and
            life.touches#(n).accessKind == AccessKind::load and life.touches#(n).op == life.consumer and
            OrderedDispatch(life.producer,life.consumer) and (if n == 2 ? true else
            (1..(n-2))->ControlFunctions::forAll { in i : Integer; life.touches#(i).accessKind != AccessKind::unknown and
                OrderedDispatch(life.touches#(i).op,life.producer) and (i == 1 or OrderedDispatch(life.firstWriter,life.touches#(i).op)) })
    }
    enum def EvidenceKind { enum certifiedWindows; enum encodedMetal; }
    item def DeviceUse {
        doc /* Ranges are half open in one canonical storage unit on the physical backing. The provider resolves suballocations and aliases before issuing these facts. Device order ranks bound all stores and consumers in every admitted execution, including visibility at the backing's scope. Incomparable events cannot be ordered by numbering one observed trace. */
        attribute backing : Integer; attribute baseCell : Integer; attribute count : Integer;
        attribute orderScope : Integer;
        attribute firstStore : Integer; attribute storesDone : Integer;
        attribute firstLoad : Integer; attribute loadsDone : Integer;
        item encoding : EncodedLifetime[0..1];
    }
    calc def WellFormed {
        in item u : DeviceUse; return : Boolean;
        u.backing >= 0 and u.baseCell >= 0 and u.count > 0 and u.firstStore >= 0 and u.firstStore < u.storesDone and
            u.storesDone <= u.firstLoad and u.firstLoad < u.loadsDone
    }
    calc def Compatible {
        in item a : DeviceUse; in item b : DeviceUse; return : Boolean;
        WellFormed(a) and WellFormed(b) and (a.backing != b.backing or a.baseCell+a.count <= b.baseCell or b.baseCell+b.count <= a.baseCell or
            (a.orderScope == b.orderScope and (a.loadsDone <= b.firstStore or b.loadsDone <= a.firstStore)))
    }
    calc def AdmittedUse {
        in item u : DeviceUse; in kind : EvidenceKind; return : Boolean;
        if kind == EvidenceKind::certifiedWindows ? WellFormed(u) else
            u.backing >= 0 and u.baseCell >= 0 and u.count > 0 and u.encoding->SequenceFunctions::size() == 1 and
            CheckedLifetime(u.encoding)
    }
    calc def MayFollow {
        in item older : DeviceUse; in item incoming : DeviceUse; in kind : EvidenceKind; return : Boolean;
        if kind == EvidenceKind::certifiedWindows ? Compatible(older,incoming) else
            AdmittedUse(older,kind) and AdmittedUse(incoming,kind) and
            (older.backing != incoming.backing or older.baseCell+older.count <= incoming.baseCell or
             incoming.baseCell+incoming.count <= older.baseCell or
             OrderedDispatch(older.encoding.consumer,incoming.encoding.firstWriter))
    }
    item def Reservation {
        doc /* One reservation for the exact binary, SSA value and original ticket. Resolution maps the bound logical view to the canonical physical range, including the representation's cell width. */
        item ticket : MetalSubmissionKey; item readView : ExecutionLineage::ProjectionRead;
        item physical : DeviceUse; attribute cellsPerColumn : Integer;
        attribute binaryId : Integer; attribute directoryEpoch : Integer; attribute qualified : Boolean;
    }
    item def Directory {
        doc /* Device scheduler's authoritative admission snapshot, including every other possibly aliased in-flight mutable lifetime, on all relevant queues. The allocator excludes persistent state, resident immutable reads, host-visible results and external writers from its scratch pool. Admission and installing this reservation consume the same directory generation atomically. */
        item others : DeviceUse[0..*]; attribute epoch : Integer; attribute coverageChecked : Boolean;
        attribute orderEvidence : EvidenceKind;
    }
    calc def CanReserve {
        in item claim : Reservation; in item original : MetalSubmissionKey; in item readView : ExecutionLineage::ProjectionRead;
        in binary : Integer; in item live : Directory; return : Boolean;
        live.coverageChecked and claim.directoryEpoch == live.epoch and claim.qualified and claim.binaryId == binary and
            SameMetalSubmission(claim.ticket.queueInstance,claim.ticket.slotId,claim.ticket.submitEpoch,
                original.queueInstance,original.slotId,original.submitEpoch) and
            ExecutionLineage::SameProjectionRead(claim.readView,readView) and AdmittedUse(claim.physical,live.orderEvidence) and
            claim.cellsPerColumn > 0 and readView.columns*claim.cellsPerColumn <= claim.physical.count and
            live.others->ControlFunctions::forAll { in other : DeviceUse; MayFollow(other,claim.physical,live.orderEvidence) }
    }
    calc def EncodedOrderBoundary {
        return : Boolean;
        item norm : DispatchBinding { attribute :>> queueId = 1; attribute :>> resourceId = 8; attribute :>> commitIndex = 4;
            attribute :>> passIndex = 0; attribute :>> callIndex = 2; attribute :>> serialPass = true; attribute :>> trackedDirect = true; }
        item head : DispatchBinding { attribute :>> queueId = 1; attribute :>> resourceId = 8; attribute :>> commitIndex = 4;
            attribute :>> passIndex = 0; attribute :>> callIndex = 3; attribute :>> serialPass = true; attribute :>> trackedDirect = true; }
        item nextWrite : DispatchBinding { attribute :>> queueId = 1; attribute :>> resourceId = 8; attribute :>> commitIndex = 5;
            attribute :>> passIndex = 0; attribute :>> callIndex = 1; attribute :>> serialPass = true; attribute :>> trackedDirect = true; }
        item untrackedAlias : DispatchBinding { attribute :>> queueId = 1; attribute :>> resourceId = 9; attribute :>> commitIndex = 5;
            attribute :>> passIndex = 0; attribute :>> callIndex = 0; attribute :>> serialPass = true; attribute :>> trackedDirect = false; }
        item nextHead : DispatchBinding { attribute :>> queueId = 1; attribute :>> resourceId = 8; attribute :>> commitIndex = 5;
            attribute :>> passIndex = 0; attribute :>> callIndex = 2; attribute :>> serialPass = true; attribute :>> trackedDirect = true; }
        item storeA : Touch { item :>> op = norm; attribute :>> accessKind = AccessKind::store; }
        item readA : Touch { item :>> op = head; attribute :>> accessKind = AccessKind::load; }
        item storeB : Touch { item :>> op = nextWrite; attribute :>> accessKind = AccessKind::store; }
        item readB : Touch { item :>> op = nextHead; attribute :>> accessKind = AccessKind::load; }
        item earlyB : Touch { item :>> op = untrackedAlias; attribute :>> accessKind = AccessKind::store; }
        item oldUse : DeviceUse { attribute :>> backing = 8; attribute :>> baseCell = 0; attribute :>> count = 8;
            item :>> encoding { item :>> firstWriter = norm; item :>> producer = norm; item :>> consumer = head; item :>> touches = (storeA,readA); } }
        item incoming : DeviceUse { attribute :>> backing = 8; attribute :>> baseCell = 0; attribute :>> count = 8;
            item :>> encoding { item :>> firstWriter = nextWrite; item :>> producer = nextWrite; item :>> consumer = nextHead; item :>> touches = (storeB,readB); } }
        item missedFirst : DeviceUse { attribute :>> backing = 8; attribute :>> baseCell = 0; attribute :>> count = 8;
            item :>> encoding { item :>> firstWriter = untrackedAlias; item :>> producer = nextWrite; item :>> consumer = nextHead; item :>> touches = (earlyB,storeB,readB); } }
        item loaded : InferenceRegion::LoadedModelBinding { attribute :>> graphPlanId = 2; attribute :>> weightsId = 5; attribute :>> tokenizerDomainId = 8; }
        item operand : ExecutionLineage::ProjectionRead { item :>> model = loaded; attribute :>> sharingDomain = 3;
            attribute :>> producerVersion = 21; attribute :>> allocationId = 8; attribute :>> generation = 5;
            attribute :>> offset = 0; attribute :>> columns = 2; attribute :>> hiddenPort = 7; attribute :>> scorePort = 9;
            attribute :>> weightViewId = 18; attribute :>> expressionId = 1; }
        item key : MetalSubmissionKey { attribute :>> queueInstance = 40; attribute :>> slotId = 1; attribute :>> submitEpoch = 12; }
        item live : Directory { item :>> others = oldUse; attribute :>> epoch = 2; attribute :>> coverageChecked = true;
            attribute :>> orderEvidence = EvidenceKind::encodedMetal; }
        item claim : Reservation { item :>> ticket = key; item :>> readView = operand; item :>> physical = incoming;
            attribute :>> cellsPerColumn = 4; attribute :>> binaryId = 901; attribute :>> directoryEpoch = 2; attribute :>> qualified = true; }
        item bad : Reservation { item :>> ticket = key; item :>> readView = operand; item :>> physical = missedFirst;
            attribute :>> cellsPerColumn = 4; attribute :>> binaryId = 901; attribute :>> directoryEpoch = 2; attribute :>> qualified = true; }
        OrderedDispatch(norm,head) and not OrderedDispatch(head,norm) and not OrderedDispatch(head,untrackedAlias) and
            CheckedLifetime(missedFirst.encoding) and CanReserve(claim,key,operand,901,live) and not CanReserve(bad,key,operand,901,live)
    }
    calc def DeviceOrderBoundary {
        return : Boolean;
        item early : DeviceUse { attribute :>> backing = 8; attribute :>> baseCell = 16; attribute :>> count = 4;
            attribute :>> orderScope = 5; attribute :>> firstStore = 0; attribute :>> storesDone = 2;
            attribute :>> firstLoad = 2; attribute :>> loadsDone = 6; }
        item next : DeviceUse { attribute :>> backing = 8; attribute :>> baseCell = 18; attribute :>> count = 4;
            attribute :>> orderScope = 5; attribute :>> firstStore = 6; attribute :>> storesDone = 7;
            attribute :>> firstLoad = 7; attribute :>> loadsDone = 8; }
        item racing : DeviceUse { attribute :>> backing = 8; attribute :>> baseCell = 19; attribute :>> count = 4;
            attribute :>> orderScope = 5; attribute :>> firstStore = 3; attribute :>> storesDone = 4;
            attribute :>> firstLoad = 4; attribute :>> loadsDone = 6; }
        item adjacent : DeviceUse { attribute :>> backing = 8; attribute :>> baseCell = 20; attribute :>> count = 4;
            attribute :>> orderScope = 7; attribute :>> firstStore = 3; attribute :>> storesDone = 4;
            attribute :>> firstLoad = 4; attribute :>> loadsDone = 6; }
        item unrelatedOrder : DeviceUse { attribute :>> backing = 8; attribute :>> baseCell = 18; attribute :>> count = 4;
            attribute :>> orderScope = 7; attribute :>> firstStore = 6; attribute :>> storesDone = 7;
            attribute :>> firstLoad = 7; attribute :>> loadsDone = 8; }
        item partialWrite : DeviceUse { attribute :>> backing = 8; attribute :>> baseCell = 32; attribute :>> count = 4;
            attribute :>> orderScope = 5; attribute :>> firstStore = 0; attribute :>> storesDone = 3;
            attribute :>> firstLoad = 2; attribute :>> loadsDone = 4; }
        Compatible(early,next) and Compatible(next,early) and Compatible(early,adjacent) and
            not Compatible(early,racing) and not Compatible(early,unrelatedOrder) and not Compatible(early,partialWrite)
    }
}
