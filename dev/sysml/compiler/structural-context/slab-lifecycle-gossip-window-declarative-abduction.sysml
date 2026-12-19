package SlabLifecycleGossipWindowAndDeclarativeAbduction {
  private import ScalarValues::*;

  part def AtomicSlabLifecycleAuthority {
    doc /* Single-source atomic lifecycle authority for slab arenas and sequences.
           Eliminates dual-write non-atomic boolean shadow fields so unlocked readers
           observe linearizable acquire-ordered state with zero skew window. */
    attribute closedAtomic : Integer;
    attribute releasedAtomic : Integer;
    attribute exactOnceRelease : Boolean;
  }

  part def FailClosedGossipWindowAndKAnonGuard {
    doc /* Fail-closed gossip wire framing and cross-session k-anonymity guard.
           Requires explicit positive anchor window 1..255 on encode/decode with zero
           0-to-6 fabrication, and collapses unattributed callers into one canonical
           anonymous session bucket capped at k-anonymity <= 1. */
    attribute minAnchorWindow : Integer = 1;
    attribute maxAnchorWindow : Integer = 255;
    attribute minKAnonymity : Integer = 8;
    attribute anonymousKCap : Integer = 1;
  }

  part def StrictDeclarativeAbductionBridge {
    doc /* Domain-agnostic declarative abduction line parser delegating strictly to
           schema-parse-structured-abduct-line with bounded decimal clamping and
           fail-closed rejection of unprefixed incident-specific legacy tokens. */
    attribute maxAbductDecimalMag : Integer = 1000000000;
    attribute allowUnprefixedIncidentTokens : Boolean = false;
  }

  part def UnifiedLifecycleGossipAbductionContext {
    part slabLifecycle : AtomicSlabLifecycleAuthority;
    part gossipGuard : FailClosedGossipWindowAndKAnonGuard;
    part abductionBridge : StrictDeclarativeAbductionBridge;
  }
}
