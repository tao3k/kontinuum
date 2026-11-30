// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package EditKvCursor {
    private import ScalarValues::*;
    private import EditKvPages::*;
    private import SequenceFunctions::size;

    item def EditPrefix;
    item def ExtendedEditPrefix :> EditPrefix {
        doc /* Persistent view of base followed by firstFed and the first draftCount draft IDs. Storage past that extent is invisible to subsequent attention. */
        item base : EditPrefix;
        attribute firstFed : Integer;
        attribute draft : Integer[1..*] ordered nonunique;
        attribute draftCount : Integer;
        assert constraint { draftCount >= 0 and draftCount <= draft->size() }
    }

    item def EditCursor {
        doc /* Entry to greedy verification. The lease covers the exact causal prefix through kvLength. The accepted token at kvLength is the next input. Positions, mask, model, adapter, KV format and numerical mode belong to this binding. */
        item prefixLease : EditPageView;
        item executionProfile; // weights, tokenizer, adapter, numerical path, positions and attention policy
        item exactPrefix : EditPrefix;
        attribute kvLength : Integer;
        attribute acceptedLength : Integer;
        attribute pendingToken : Integer;
        bind prefixLease.visibleLength = kvLength;
        assert constraint { kvLength >= 0 and acceptedLength == kvLength + 1 }
    }
    action def AdoptEditPrefix {
        doc /* Publish the verifier's retained pages at the accepted exclusive end. This operation changes the mapping and length without replaying inputs, copying KV payloads or clearing hidden slots. Fully excluded pages remain subject to existing host retains and device pins. */
        in item before : EditCursor;
        in item verifiedTail : EditPageView;
        in draft : Integer[1..*] ordered nonunique;
        in emitted : Integer;
        in lastEmitted : Integer;
        out item resultCursor : EditCursor;
        item acceptedPrefix : ExtendedEditPrefix;
        bind resultCursor.executionProfile = before.executionProfile;
        bind resultCursor.prefixLease.arena = verifiedTail.arena;
        bind resultCursor.prefixLease.width = verifiedTail.width;
        assert constraint {
            IsInPlaceCut(verifiedTail.pageIds, verifiedTail.visibleLength,
                resultCursor.prefixLease.pageIds, resultCursor.kvLength, verifiedTail.width)
        }
        bind resultCursor.exactPrefix = acceptedPrefix;
        bind acceptedPrefix.base = before.exactPrefix;
        bind acceptedPrefix.firstFed = before.pendingToken;
        bind acceptedPrefix.draft = draft;
        assert constraint { acceptedPrefix.draftCount == emitted - 1 }
        assert constraint {
            emitted > 0 and resultCursor.kvLength == before.kvLength + emitted and resultCursor.pendingToken == lastEmitted
        }
    }
}
