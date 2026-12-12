package KontinuumDelcDeclarativeCausalOperator {
  private import ScalarValues::*;

  part def DeclarativeCausalOperatorContract {
    attribute domainAgnosticDeclarativeSchema        : Boolean = true;
    attribute universalRank3FactImmutability         : Boolean = true;
    attribute failClosedResourceDeltaEnvelopes       : Boolean = true;
    attribute ambiguityPreservingStructuredLifter    : Boolean = true;
    attribute schemaKeyedStarRootPrefixIsolation     : Boolean = true;
    attribute perTenantIsolatedLineageRegistry       : Boolean = true;
    attribute proofAstDefaultAndRenderInvariantGuard : Boolean = true;
    attribute zeroRawModelSessionVectorRef           : Boolean = true;
  }

  requirement def <'REQ-DELC-60'> DeclarativeCausalOperatorRequirement {
    doc /*
     * DeclarativeCausalOperator: replaces hardcoded domain vocabulary, substring
     * prompt-injection Lifter parsing, single-domain root prefix thrashing,
     * raw `(vector-ref sess ...)` indexing, global cross-tenant lineage singletons,
     * and default autoregressive GPU rendering with multi-platform `:clan/poo`
     * Features under `reasoning/temporal-causality/features/declarative-operator/`
     * and `server/http-plane/features/causal-operator/`. Enforces Universal Rank-3
     * Fact Immutability over arbitrary `(subject, pred)` pairs, fail-closed resource
     * envelopes (undeclared resources locked at `delta = 0`), ambiguity-preserving
     * tokenized Lifter output emitting Dusa multi-world belief branches, schema-digest
     * Star-Root prefix isolation, per-tenant isolated lineage sessions, minimal
     * per-round device lock scope, and Proof-AST default rendering with neural
     * endorsement invariant verification.
     */
    subject c : DeclarativeCausalOperatorContract;
    require constraint {
      c.domainAgnosticDeclarativeSchema and
      c.universalRank3FactImmutability and
      c.failClosedResourceDeltaEnvelopes and
      c.ambiguityPreservingStructuredLifter and
      c.schemaKeyedStarRootPrefixIsolation and
      c.perTenantIsolatedLineageRegistry and
      c.proofAstDefaultAndRenderInvariantGuard and
      c.zeroRawModelSessionVectorRef
    }
  }

  calc def Audit {
    return ok : Boolean;
    part c : DeclarativeCausalOperatorContract;
    c.domainAgnosticDeclarativeSchema and
    c.universalRank3FactImmutability and
    c.failClosedResourceDeltaEnvelopes and
    c.ambiguityPreservingStructuredLifter and
    c.schemaKeyedStarRootPrefixIsolation and
    c.perTenantIsolatedLineageRegistry and
    c.proofAstDefaultAndRenderInvariantGuard and
    c.zeroRawModelSessionVectorRef
  }
}
