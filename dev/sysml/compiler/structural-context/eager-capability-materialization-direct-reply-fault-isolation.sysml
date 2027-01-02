package EagerCapabilityMaterializationDirectReplyFaultIsolation {
  private import ScalarValues::*;

  part def CapabilityMaterializationGate {
    attribute materializedBeforePublication : Boolean;
    attribute staticDefaultsMaterialized : Boolean;
    attribute scopedOverridesMaterialized : Boolean;
    attribute concurrentSlotRaceFaults : Integer;
  }

  part def DirectReplyCallbackIsolation {
    attribute wireReceiverLoopAlive : Boolean;
    attribute atomicFaultCounterEnabled : Boolean;
    attribute silentVoidCatchPresent : Boolean;
  }

  requirement def RequireEagerCapabilityMaterialization {
    doc /* Every capability and execution-engine prototype must materialize
           its lazy slot cache before concurrent multi-thread publication,
           scoped override binding, or default fallback exposure. */
  }

  requirement def RequireObservableDirectReplyFaultIsolation {
    doc /* Inbound DirectReplyPeer callback dispatch must isolate the wire
           receiver loop from callback exceptions while atomically accounting
           every callback fault with zero silent void catches. */
  }

  part def RuntimeStructuralClosure {
    part capGate : CapabilityMaterializationGate;
    part replyIsolation : DirectReplyCallbackIsolation;

    satisfy requirement RequireEagerCapabilityMaterialization by capGate;
    satisfy requirement RequireObservableDirectReplyFaultIsolation by replyIsolation;
  }
}
