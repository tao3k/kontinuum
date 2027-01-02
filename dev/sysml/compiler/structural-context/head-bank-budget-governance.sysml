package KontinuumHeadBankBudgetGovernance {
    private import ScalarValues::*;

    attribute maxSlotsLimit : Integer = 64;
    attribute qkBlockElems : Integer = 256;
    attribute qkBlockBytes : Integer = 210;
    attribute bpsDenom : Integer = 10000;
    attribute minHeadroomBps : Integer = 500;
    attribute maxHeadroomBps : Integer = 8000;
    attribute tailElemBytes : Integer = 4;
    attribute actElemBytes : Integer = 1;
    attribute candOutBytes : Integer = 12;

    attribute manifestMicrokernelCount : Integer = 7;
    attribute manifestEmmuCount : Integer = 5;
    attribute manifestMeshCount : Integer = 5;
    attribute manifestTotalCount : Integer = 17;

    attribute exactLegacyPostRoutes : Integer = 12;
    attribute exactMeshPostRoutes : Integer = 2;
    attribute exactTotalPostRoutes : Integer = 14;

    attribute rootSsFileLimit : Integer = 0;
    attribute topLevelBinFilesLimit : Integer = 0;
    attribute subpackageCount : Integer = 11;
    attribute maxModuleLoc : Integer = 800;

    calc def HandleTotalBytes {
        in vocab : Integer;
        in hiddenBlocks : Integer;
        in maxReqs : Integer;
        in maxCands : Integer;
        return : Integer =
            (vocab * hiddenBlocks * qkBlockBytes)
            + (maxReqs * (hiddenBlocks * qkBlockElems) * (tailElemBytes + actElemBytes))
            + (maxReqs * maxCands * candOutBytes);
    }

    calc def EffectiveBudgetScaled {
        in staticCap : Integer;
        in umaAvail : Integer;
        in minReserve : Integer;
        in headroomBps : Integer;
        in probeOk : Boolean;
        in fallbackCap : Integer;
        return : Integer =
            if not probeOk ?
                ((if staticCap <= fallbackCap ? staticCap else fallbackCap) * bpsDenom)
            else if umaAvail <= minReserve ?
                0
            else
                (if (staticCap * bpsDenom) <= ((umaAvail - minReserve) * headroomBps) ?
                 (staticCap * bpsDenom)
                 else ((umaAvail - minReserve) * headroomBps));
    }

    calc def AdmissionFits {
        in activeBytes : Integer;
        in openingBytes : Integer;
        in idleRetainedBytes : Integer;
        in incomingBytes : Integer;
        in budgetBytes : Integer;
        return : Boolean =
            activeBytes >= 0 and openingBytes >= 0 and idleRetainedBytes >= 0
            and incomingBytes > 0 and budgetBytes >= 0
            and (activeBytes + openingBytes + idleRetainedBytes + incomingBytes) <= budgetBytes;
    }

    calc def MultiVictimConservation {
        in opened : Integer;
        in active : Integer;
        in idle : Integer;
        in closed : Integer;
        in evictedNow : Integer;
        return : Boolean =
            evictedNow >= 0 and idle >= evictedNow
            and opened == active + idle + closed
            and opened == active + (idle - evictedNow) + (closed + evictedNow);
    }

    calc def ModularityOk {
        in rootSsFiles : Integer;
        in topLevelBinFiles : Integer;
        in subpkgs : Integer;
        in digitFilenames : Integer;
        in staleFlatImports : Integer;
        in maxLocObserved : Integer;
        return : Boolean =
            rootSsFiles == rootSsFileLimit
            and topLevelBinFiles == topLevelBinFilesLimit
            and subpkgs >= subpackageCount
            and digitFilenames == 0
            and staleFlatImports == 0
            and maxLocObserved < maxModuleLoc;
    }

    part def BudgetedHeadBankContract {
        attribute staticCapBytes : Integer = 33554432;
        attribute fallbackCapBytes : Integer = 16777216;
        attribute minReserveBytes : Integer = 536870912;
        attribute headroomBps : Integer = 2500;
        attribute sampleUmaAvailBytes : Integer = 4294967296;
        attribute smallVocab : Integer = 32768;
        attribute largeVocab : Integer = 65536;
        attribute hiddenDim : Integer = 256;
        attribute maxReqs : Integer = 4;
        attribute maxCands : Integer = 64;
    }

    calc def Audit {
        return : Boolean =
            (manifestMicrokernelCount + manifestEmmuCount + manifestMeshCount == manifestTotalCount)
            and (exactLegacyPostRoutes + exactMeshPostRoutes == exactTotalPostRoutes)
            and (HandleTotalBytes(32768, 1, 4, 64) == 6889472)
            and (HandleTotalBytes(65536, 1, 4, 64) == 13770752)
            and (HandleTotalBytes(65536, 1, 4, 64) > HandleTotalBytes(32768, 1, 4, 64))
            and (EffectiveBudgetScaled(33554432, 4294967296, 536870912, 2500, true, 16777216) == 33554432 * bpsDenom)
            and (EffectiveBudgetScaled(33554432, 600000000, 536870912, 2500, true, 16777216) == 15782272 * bpsDenom)
            and (EffectiveBudgetScaled(33554432, 400000000, 536870912, 2500, true, 16777216) == 0)
            and (EffectiveBudgetScaled(33554432, 4294967296, 536870912, 2500, false, 16777216) == 16777216 * bpsDenom)
            and AdmissionFits(0, 0, 0, 13770752, 16777216)
            and (not AdmissionFits(6889472, 0, 0, 13770752, 16777216))
            and MultiVictimConservation(5, 1, 2, 2, 2)
            and ModularityOk(0, 0, 11, 0, 0, 797)
            and (not ModularityOk(1, 0, 11, 0, 0, 797))
            and (not ModularityOk(0, 1, 11, 0, 0, 797))
            and (not ModularityOk(4, 0, 11, 0, 0, 797))
            and (not ModularityOk(0, 0, 11, 1, 0, 797))
            and (not ModularityOk(0, 0, 11, 0, 0, 800));
    }
}
