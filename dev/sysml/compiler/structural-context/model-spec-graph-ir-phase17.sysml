// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumModelSpecPhase17 {
    private import ScalarValues::*;

    /* Phase 17A — Declarative ModelSpec Graph IR & External Bare-Pointer
     * Commodity Linear Provider (`kappa -> 1.0`, Zero Python, Zero libtorch).
     *
     * Decouples model topology description (Dense GQA, QK-Norm, GQA+MoE,
     * DeepSeek MLA + DSA Sparse-MLA + Sparse MoE) from backend execution kernels
     * and plugs a real bare-MTLBuffer MPSMatrixMultiplication provider behind
     * `kont_linear_register_external()` with strict fail-closed Audit0ULP custody. */

    part def ModelSpecDescriptor {
        attribute attnKindCode : Integer;      // 0=GQA, 1=GQA_QKNORM, 2=MLA_LATENT, 3=MLA_SPARSE_DSA
        attribute ffnKindCode : Integer;       // 0=DENSE_SWIGLU, 1=SPARSE_MOE
        attribute ropeKindCode : Integer;      // 0=INTERLEAVED, 1=NEOX
        attribute layerOpCount : Integer;
        attribute derivedFromWeights : Boolean;
        attribute nameIndependentDispatch : Boolean;
    }

    part def BarePtrCommodityProvider {
        attribute supportsAudit0Ulp : Boolean;
        attribute bareDevicePointer : Boolean;
        attribute zeroPython : Boolean;
        attribute zeroLibtorch : Boolean;
        attribute zeroHostCopy : Boolean;
        attribute auditDispatches : Integer;
        attribute fastDispatches : Integer;
    }

    calc def Phase17ModelSpecAdmitted {
        in specDerivedFromWeights : Boolean;
        in dispatchNameIndependent : Boolean;
        in layerOpCount : Integer;
        in providerBarePtr : Boolean;
        in providerZeroPython : Boolean;
        in providerZeroLibtorch : Boolean;
        in providerZeroHostCopy : Boolean;
        in providerSupportsAudit : Boolean;
        in auditModeExternalDispatches : Integer;
        in fastModeExternalDispatches : Integer;
        return ok : Boolean =
            specDerivedFromWeights
            and dispatchNameIndependent
            and (layerOpCount >= 5)
            and (layerOpCount <= 10)
            and providerBarePtr
            and providerZeroPython
            and providerZeroLibtorch
            and providerZeroHostCopy
            and ((not providerSupportsAudit) implies (auditModeExternalDispatches == 0))
            and (fastModeExternalDispatches > 0);
    }

    part def ModelSpecAndCommoditySubstrate {
        part gqaSpec : ModelSpecDescriptor {
            attribute redefines attnKindCode = 1;
            attribute redefines ffnKindCode = 0;
            attribute redefines ropeKindCode = 1;
            attribute redefines layerOpCount = 8;
            attribute redefines derivedFromWeights = true;
            attribute redefines nameIndependentDispatch = true;
        }
        part mlaMoeSpec : ModelSpecDescriptor {
            attribute redefines attnKindCode = 3;
            attribute redefines ffnKindCode = 1;
            attribute redefines ropeKindCode = 1;
            attribute redefines layerOpCount = 7;
            attribute redefines derivedFromWeights = true;
            attribute redefines nameIndependentDispatch = true;
        }
        part mpsBarePtrExt : BarePtrCommodityProvider {
            attribute redefines supportsAudit0Ulp = false;
            attribute redefines bareDevicePointer = true;
            attribute redefines zeroPython = true;
            attribute redefines zeroLibtorch = true;
            attribute redefines zeroHostCopy = true;
            attribute redefines auditDispatches = 0;
            attribute redefines fastDispatches = 128;
        }
        attribute gqaAdmitted : Boolean = Phase17ModelSpecAdmitted(
            gqaSpec.derivedFromWeights,
            gqaSpec.nameIndependentDispatch,
            gqaSpec.layerOpCount,
            mpsBarePtrExt.bareDevicePointer,
            mpsBarePtrExt.zeroPython,
            mpsBarePtrExt.zeroLibtorch,
            mpsBarePtrExt.zeroHostCopy,
            mpsBarePtrExt.supportsAudit0Ulp,
            mpsBarePtrExt.auditDispatches,
            mpsBarePtrExt.fastDispatches
        );
        attribute mlaMoeAdmitted : Boolean = Phase17ModelSpecAdmitted(
            mlaMoeSpec.derivedFromWeights,
            mlaMoeSpec.nameIndependentDispatch,
            mlaMoeSpec.layerOpCount,
            mpsBarePtrExt.bareDevicePointer,
            mpsBarePtrExt.zeroPython,
            mpsBarePtrExt.zeroLibtorch,
            mpsBarePtrExt.zeroHostCopy,
            mpsBarePtrExt.supportsAudit0Ulp,
            mpsBarePtrExt.auditDispatches,
            mpsBarePtrExt.fastDispatches
        );
    }

    part phase17ModelSpecSubstrate : ModelSpecAndCommoditySubstrate;

    calc def Phase17ModelSpecBoundary {
        return ok : Boolean =
            phase17ModelSpecSubstrate.gqaAdmitted
            and phase17ModelSpecSubstrate.mlaMoeAdmitted;
    }
}
