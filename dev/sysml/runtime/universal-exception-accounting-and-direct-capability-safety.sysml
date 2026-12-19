package UniversalExceptionAccountingAndDirectCapabilitySafety {
    private import ScalarValues::*;

    requirement def UniversalExceptionAccountingRequirement {
        doc /* Every caught exception across all four runtime primitives
             * (with-catch, with-exception-catcher, try/catch, and aborting
             * with-exception-handler) whose handler discards the exception
             * object MUST atomically increment its module fault counter while
             * preserving exact cleanup and fallback semantics. */
        attribute faultCount : Integer;
        attribute resetCleared : Integer;
        attribute caughtTotal : Integer;
        attribute silentDropCount : Integer;
    }

    requirement def DirectRuntimeCapabilityBindingRequirement {
        doc /* Core runtime capabilities (controlRuntime, atomicSync,
             * concurrentSync, actorProtocol) bind directly without
             * compile-time cond-expand import-module capability probes or
             * dead portable-runtime fallback union branches. */
        attribute directBoundCount : Integer;
        attribute capabilityProbeCount : Integer;
        attribute deadPortableBranches : Integer;
    }

    part def UniversalExceptionAccountingSupervisor {
        attribute faultCount : Integer;
        attribute resetCleared : Integer;
        attribute caughtTotal : Integer;
        attribute caughtWithCatch : Integer;
        attribute caughtExcCatcher : Integer;
        attribute caughtTryCatch : Integer;
        attribute caughtAbortHandler : Integer;
        attribute silentDropCount : Integer;
        attribute directBoundCount : Integer;
        attribute capabilityProbeCount : Integer;
        attribute deadPortableBranches : Integer;
    }

    verification def VerifyUniversalExceptionAccountingAndDirectCapability {
        subject supervisor : UniversalExceptionAccountingSupervisor;
        objective {
            verify requirement reqAccounting : UniversalExceptionAccountingRequirement;
            verify requirement reqDirectBind : DirectRuntimeCapabilityBindingRequirement;
        }
    }
}
