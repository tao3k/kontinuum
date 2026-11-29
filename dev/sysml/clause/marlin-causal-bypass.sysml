// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package MarlinCausalBypass {
    private import ScalarValues::*;

    enum def ThinkingTier {
        enum decline;
        enum bypassZeroThinking;
        enum linearDeltaThinking;
        enum fullColdThinking;
    }

    calc def EventInvalidatesSince {
        in sealedValid : Integer;
        in sealedKnowledge : Integer;
        in queryValid : Integer;
        in queryKnowledge : Integer;
        in eventValid : Integer;
        in eventKnowledge : Integer;
        return : Boolean;
        eventValid <= queryValid and
            eventKnowledge <= queryKnowledge and
            (eventValid > sealedValid or eventKnowledge > sealedKnowledge)
    }

    calc def SelectMarlinTier {
        in policyAuthorized : Boolean;
        in taintClean : Boolean;
        in coneDirty : Boolean;
        in from0Ulp : Boolean;
        in queryMatches : Boolean;
        in producerMatches : Boolean;
        in kvPrefixClean : Boolean;
        return : ThinkingTier;
        if not policyAuthorized or not taintClean ? ThinkingTier::decline
        else if not coneDirty and from0Ulp and queryMatches and producerMatches ? ThinkingTier::bypassZeroThinking
        else if kvPrefixClean ? ThinkingTier::linearDeltaThinking
        else ThinkingTier::fullColdThinking
    }

    calc def MayPromoteCausalEvidence {
        in is0Ulp : Boolean;
        in taintClean : Boolean;
        in policyAuthorized : Boolean;
        return : Boolean;
        is0Ulp and taintClean and policyAuthorized
    }

    calc def MarlinCausalBypassBoundary {
        return : Boolean;
        // 1. Bi-temporal retraction on knowledge axis invalidates even if validTime is unchanged
        EventInvalidatesSince(10, 5, 10, 6, 10, 6) and
        // 2. Older event before sealed cut does not invalidate
        not EventInvalidatesSince(10, 5, 10, 6, 9, 4) and
        // 3. Future event beyond query cut is not visible
        not EventInvalidatesSince(10, 5, 10, 6, 11, 6) and
        // 4. Tier 0 Zero-Thinking Bypass requires clean cone + 0-ULP + exact query/producer + untainted
        SelectMarlinTier(true, true, false, true, true, true, true) == ThinkingTier::bypassZeroThinking and
        // 5. Dirty bi-temporal cone drops to Tier 1 Linear-Lineage Delta (never bypasses)
        SelectMarlinTier(true, true, true, true, true, true, true) == ThinkingTier::linearDeltaThinking and
        // 6. Missing 0-ULP provenance blocks Tier 0 bypass
        SelectMarlinTier(true, true, false, false, true, true, true) == ThinkingTier::linearDeltaThinking and
        // 7. Dirty cone + dirty prefix falls back to Tier 2 Cold Thinking
        SelectMarlinTier(true, true, true, true, true, true, false) == ThinkingTier::fullColdThinking and
        // 8. Tainted or unauthorized input fails closed
        SelectMarlinTier(true, false, false, true, true, true, true) == ThinkingTier::decline and
        SelectMarlinTier(false, true, false, true, true, true, true) == ThinkingTier::decline and
        // 9. Track C 0-ULP promotion gate
        MayPromoteCausalEvidence(true, true, true) and
        not MayPromoteCausalEvidence(false, true, true) and
        not MayPromoteCausalEvidence(true, false, true)
    }
}
