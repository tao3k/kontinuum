// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package HybridStateRecovery {
    private import ScalarValues::*;
    private import InferenceRegion::LoadedModelBinding;
    private import InferenceRegion::SameLoadedModel;

    item def HybridCut {
        doc /* Source identity for an immutable retained history. originId authenticates the producer, original command and row, branch lineage and component layout. The position counts adopted inputs. A saved root may be resumed several times. */
        item model : LoadedModelBinding;
        attribute originId : Integer; attribute position : Integer;
    }
    calc def SameHybridCut {
        in item expected : HybridCut; in item found : HybridCut; return : Boolean;
        expected.position >= 0 and expected.position == found.position and
            expected.originId == found.originId and SameLoadedModel(expected.model,found.model)
    }
    calc def PairRecoverable {
        doc /* The readable KV starts at absolute position zero. The cell anchor and every driver in the half-open replay interval refer to this same retained history. The provider qualifies causal order, contents, arithmetic and read lifetime. */
        in item expected : HybridCut; in item kvFrom : HybridCut; in item cellFrom : HybridCut;
        in kvEnd : Integer; in anchor : Integer; in driverStart : Integer; in driverEnd : Integer;
        in operandsQualified : Boolean;
        return : Boolean;
        SameHybridCut(expected,kvFrom) and SameHybridCut(expected,cellFrom) and operandsQualified and
            kvEnd >= expected.position and anchor >= 0 and anchor <= expected.position and
            (anchor == expected.position or (driverStart >= 0 and driverStart <= anchor and driverEnd >= expected.position))
    }
    item def RecoveryMaterial {
        item kvFrom : HybridCut; item cellFrom : HybridCut;
        attribute kvEnd : Integer; attribute anchor : Integer;
        attribute driverStart : Integer; attribute driverEnd : Integer;
        attribute operandsQualified : Boolean;
    }

    calc def CanApplyBlockTransition {
        doc /* Applies a transform to the current incoming state. The provider refines
           the full live state and every requested observation under the selected arithmetic. */
        in operandsEqual : Boolean; in freshInputAvailable : Boolean; in completeState : Boolean;
        in observationsCovered : Boolean; in providerQualified : Boolean; return : Boolean;
        operandsEqual and freshInputAvailable and completeState and observationsCovered and providerQualified
    }
}
