// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package ClauseSuffixReuse {
    private import ScalarValues::*;
    private import Kontinuum::*;

    requirement def EarliestCertifiedSuffix :> KontinuumInvariant {
        doc /* After a revision, examine aligned occurrences in the order reached
        by the repaired branch. POO certifies the old suffix delta and all
        observations up to its effect horizon. ASCENT answers on one live head.
        A known empty relation answer is a value. An unavailable answer blocks
        reuse. The owner consumes the grant once and keeps the repaired prefix. */
    }
    calc def CanAttach {
        in aligned : Boolean;
        in complete : Boolean;
        in missingAnswer : Boolean;
        in differentAnswer : Boolean;
        in ownerReady : Boolean;
        return : Boolean;
        aligned and complete and not missingAnswer and not differentAnswer and ownerReady
    }
    action def AdoptSuffix {
        in aligned : Boolean;
        in complete : Boolean;
        in missingAnswer : Boolean;
        in differentAnswer : Boolean;
        in ownerReady : Boolean;
        in earlierCertified : Boolean;
        out attachHere : Boolean;
        assert constraint {
            attachHere == (not earlierCertified and
                CanAttach(aligned, complete, missingAnswer, differentAnswer, ownerReady))
        }
    }
    dependency tracks from kontinuumEngine::verificationPlane::paper to EarliestCertifiedSuffix;
    dependency verifies from kontinuumEngine::verificationPlane::clauseSuffixRejoinProof to AdoptSuffix;
    dependency selects from kontinuumEngine::compilerPlane::ascentScheduler to CanAttach;
}
