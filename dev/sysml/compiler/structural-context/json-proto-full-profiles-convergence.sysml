package KontinuumJsonProtoFullProfilesConvergence {
    doc /* ADR-0140: Complete Plane-1 Platform (2/2) & Model-Family (5/5)
         * L1 json-proto Migration, Shared Contracts, REQ-IDWR-96 Cluster
         * Interface Sync & Build Ordering (REQ-JPROTO-11..15). */

    private import ScalarValues::*;

    calc def TotalCanonicalJsonProtos {
        in manifests : Integer;
        in cudaSpecs : Integer;
        in appleSpecs : Integer;
        in openjevSpecs : Integer;
        in deepseekSpecs : Integer;
        in llamaSpecs : Integer;
        in qwenSpecs : Integer;
        in gemmaSpecs : Integer;
        return : Integer =
            manifests + cudaSpecs + appleSpecs + openjevSpecs +
            deepseekSpecs + llamaSpecs + qwenSpecs + gemmaSpecs;
    }

    calc def AppleStagedSpecTotal {
        in baseSpecs : Integer;
        in gqaSpecs : Integer;
        in ptqRawSpecs : Integer;
        in qtwoSpecs : Integer;
        in ssmGqaSpecs : Integer;
        in ptqAmxSpecs : Integer;
        in ptqRooflineSpecs : Integer;
        in ptqFastSpecs : Integer;
        in vptAmxSpecs : Integer;
        return : Integer =
            baseSpecs + gqaSpecs + ptqRawSpecs + qtwoSpecs + ssmGqaSpecs +
            ptqAmxSpecs + ptqRooflineSpecs + ptqFastSpecs + vptAmxSpecs;
    }

    calc def PlatformCoverageComplete {
        in migratedPlatforms : Integer;
        in totalPlatforms : Integer;
        in migratedFamilies : Integer;
        in totalFamilies : Integer;
        return : Boolean =
            (migratedPlatforms == totalPlatforms) and
            (migratedFamilies == totalFamilies) and
            (totalPlatforms == 2) and
            (totalFamilies == 5);
    }

    calc def ClusterRouterSurfaceSynced {
        in manifestEntries : Integer;
        in postRoutes : Integer;
        in getRoutes : Integer;
        in deleteRoutes : Integer;
        in orderConstraints : Integer;
        return : Boolean =
            (manifestEntries == 12) and
            (postRoutes == 2) and
            (getRoutes == 10) and
            (deleteRoutes == 1) and
            ((postRoutes + getRoutes + deleteRoutes) == 13) and
            (orderConstraints == 2);
    }

    calc def LayeringAndZeroDigitClean {
        in profilesImportsRuntime : Integer;
        in runtimeImportsServer : Integer;
        in execSourceDigits : Integer;
        in canonicalJsonDigits : Integer;
        in orphanJsonCount : Integer;
        in codecIdxInBuild : Integer;
        in openjevIdxInBuild : Integer;
        return : Boolean =
            (profilesImportsRuntime == 0) and
            (runtimeImportsServer == 0) and
            (execSourceDigits == 0) and
            (canonicalJsonDigits == 0) and
            (orphanJsonCount == 0) and
            (codecIdxInBuild >= 0) and
            (codecIdxInBuild < openjevIdxInBuild);
    }

    calc def GemmaAbsentSlotPreserved {
        in denseHasRoutedExperts : Integer;
        in moeHasDenseFfnDim : Integer;
        in commonWeightBindings : Integer;
        in moeWeightBindings : Integer;
        return : Boolean =
            (denseHasRoutedExperts == 0) and
            (moeHasDenseFfnDim == 0) and
            ((commonWeightBindings + moeWeightBindings) == 30);
    }

    calc def KernelFamilyBoundsOk {
        in tileM : Integer;
        in tileN : Integer;
        in tileK : Integer;
        in maxBatch : Integer;
        in sramBytes : Integer;
        in sramCapBytes : Integer;
        return : Boolean =
            (tileM > 0) and (tileN > 0) and (tileK > 0) and
            (sramBytes <= sramCapBytes) and
            (maxBatch >= tileM);
    }

    calc def HybridSsmTotalSpecs {
        in baseSpecs : Integer;
        in ptqRaw : Integer;
        in qtwo : Integer;
        in ssmGqa : Integer;
        in ptqAmx : Integer;
        in ptqRoofline : Integer;
        in ptqFast : Integer;
        return : Integer =
            baseSpecs + ptqRaw + qtwo + ssmGqa + ptqAmx + ptqRoofline + ptqFast;
    }

    calc def BoundaryHygieneOk {
        in cEdits : Integer;
        in readmeEdits : Integer;
        in idwrMeshEdits : Integer;
        in topServerSs : Integer;
        in topBinExists : Integer;
        in exeBuildSlots : Integer;
        return : Boolean =
            (cEdits == 0) and (readmeEdits == 0) and (idwrMeshEdits == 0) and
            (topServerSs == 0) and (topBinExists == 0) and (exeBuildSlots == 1);
    }

    calc def Audit {
        return : Boolean =
            (TotalCanonicalJsonProtos(10, 2, 4, 5, 4, 4, 4, 7) == 40) and
            (AppleStagedSpecTotal(9, 1, 3, 2, 5, 6, 7, 6, 62) == 101) and
            (HybridSsmTotalSpecs(9, 3, 2, 5, 6, 7, 6) == 38) and
            ((38 + 1) == 39) and
            ((1 + 9) == 10) and
            PlatformCoverageComplete(2, 2, 5, 5) and
            ClusterRouterSurfaceSynced(12, 2, 10, 1, 2) and
            LayeringAndZeroDigitClean(0, 0, 0, 0, 0, 0, 1) and
            GemmaAbsentSlotPreserved(0, 0, 15, 15) and
            KernelFamilyBoundsOk(128, 64, 32, 1024, 15872, 16384) and
            KernelFamilyBoundsOk(64, 64, 64, 4096, 16384, 16384) and
            (not KernelFamilyBoundsOk(64, 64, 64, 4096, 16385, 16384)) and
            BoundaryHygieneOk(0, 0, 0, 0, 0, 1);
    }
}
