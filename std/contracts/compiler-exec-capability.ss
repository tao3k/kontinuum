;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Compiler Execution & Rollback Capability Slices
;;; (`std/contracts/compiler-exec-capability.ss`).
;;;
;;; Built natively on `:tao3k/kontinuum/std/contracts/capability-mop`
;;; (open POO prototypes inheriting `CapabilitySliceBase.`, `:clan/poo/type`
;;; `Record` `ProcedureType` contracts enforced via CLOS `contract-and`,
;;; wait-free atomic persistent-map registry, and open CLOS `capability-invoke`
;;; / `capability-predicate?` generics; Lean 4 Theorems 62-65).
;;;
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import (only-in :clan/poo/object .def .o .mix force-object)
        (only-in :clan/poo/type define-type Record)
        "types.ss"
        "capability-mop.ss")

(export
  ;; POO Capability Slice Prototypes & Checked Record Contracts
  CompilerBatchExecContract    CompilerBatchExecCap.
  CompilerBitsetContract       CompilerBitsetCap.
  CompilerMetalEvalContract    CompilerMetalEvalCap.
  CompilerContinuationContract CompilerContinuationCap.
  CompilerRecurrentKvContract  CompilerRecurrentKvCap.
  ;; Checked Prototype Constructors & Predicates
  make-compiler-batch-exec-capability   compiler-batch-exec-capability?
  make-compiler-bitset-capability       compiler-bitset-capability?
  make-compiler-metal-eval-capability   compiler-metal-eval-capability?
  make-compiler-continuation-capability compiler-continuation-capability?
  make-compiler-recurrent-kv-capability compiler-recurrent-kv-capability?
  ;; Wait-Free Registration & Scoped Override Facade (delegated to `CapabilityRegistry.`)
  register-compiler-batch-exec-capability!
  unregister-compiler-batch-exec-capability!
  active-compiler-batch-exec-capability
  with-compiler-batch-exec-capability
  register-compiler-bitset-capability!
  unregister-compiler-bitset-capability!
  active-compiler-bitset-capability
  with-compiler-bitset-capability
  register-compiler-metal-eval-capability!
  unregister-compiler-metal-eval-capability!
  active-compiler-metal-eval-capability
  with-compiler-metal-eval-capability
  register-compiler-continuation-capability!
  unregister-compiler-continuation-capability!
  active-compiler-continuation-capability
  with-compiler-continuation-capability
  register-compiler-recurrent-kv-capability!
  unregister-compiler-recurrent-kv-capability!
  active-compiler-recurrent-kv-capability
  with-compiler-recurrent-kv-capability
  ;; Fail-Closed Handle Predicates & POO Contract
  compiler-cap-kv-pool?
  compiler-cap-backtrack-effect?
  CompilerKvPoolHandleType
  ;; Batch-Exec Slice Blind MOP Ops
  compiler-cap-batch-ctx-create
  compiler-cap-batch-ctx-destroy!
  compiler-cap-batch-reset!
  compiler-cap-batch-push-unmasked!
  compiler-cap-batch-push!
  compiler-cap-batch-exec!
  compiler-cap-batch-result-token
  ;; Bitset Slice Blind MOP Ops
  compiler-cap-bitset-create
  compiler-cap-bitset-allow!
  compiler-cap-bitset-destroy!
  ;; Metal-Eval Slice Blind MOP Ops
  compiler-cap-metal-available
  compiler-cap-metal-eval-reset-worker!
  compiler-cap-metal-eval-is-healthy
  compiler-cap-metal-eval-last-compile-us
  compiler-cap-metal-eval-last-baseline-us
  compiler-cap-metal-eval-last-candidate-us
  compiler-cap-metal-eval-candidate-0ulp!
  ;; Continuation Slice Blind MOP Ops & Syntax
  compiler-cap-reset-thunk
  compiler-cap-reset
  compiler-cap-backtrack!
  ;; Recurrent-KV Slice Blind MOP Ops
  compiler-cap-make-initial-paged-state
  compiler-cap-state-fork
  compiler-cap-state-append-token
  compiler-cap-state-reclaim!
  compiler-cap-state-tokens
  compiler-cap-kv-pool-stats)

(declare (block) (standard-bindings) (extended-bindings))

;; ── 1. Typed POO Record Contracts & Open Capability Prototypes ─────────────

(define-type CompilerBatchExecContract
  (.mix (Record ctx-create:    [ProcedureType]
                ctx-destroy!:  [ProcedureType]
                reset!:        [ProcedureType]
                push-unmasked!: [ProcedureType]
                push!:         [ProcedureType]
                exec!:         [ProcedureType]
                result-token:  [ProcedureType])
        CapabilitySliceContract))

(.def (CompilerBatchExecCap. self [CapabilitySliceBase.])
  feature-name: 'compiler-batch-exec-capability
  slice-name:   'compiler.batch-exec
  .contract:    CompilerBatchExecContract)

(define-type CompilerBitsetContract
  (.mix (Record create:   [ProcedureType]
                allow!:   [ProcedureType]
                destroy!: [ProcedureType])
        CapabilitySliceContract))

(.def (CompilerBitsetCap. self [CapabilitySliceBase.])
  feature-name: 'compiler-bitset-capability
  slice-name:   'compiler.bitset
  .contract:    CompilerBitsetContract)

(define-type CompilerMetalEvalContract
  (.mix (Record metal-available:     [ProcedureType]
                reset-worker!:       [ProcedureType]
                is-healthy:          [ProcedureType]
                last-compile-us:     [ProcedureType]
                last-baseline-us:    [ProcedureType]
                last-candidate-us:   [ProcedureType]
                eval-candidate-0ulp!: [ProcedureType])
        CapabilitySliceContract))

(.def (CompilerMetalEvalCap. self [CapabilitySliceBase.])
  feature-name: 'compiler-metal-eval-capability
  slice-name:   'compiler.metal-eval
  .contract:    CompilerMetalEvalContract)

(define-type CompilerContinuationContract
  (.mix (Record reset-thunk:       [ProcedureType]
                backtrack!:        [ProcedureType]
                backtrack-effect?: [ProcedureType])
        CapabilitySliceContract))

(.def (CompilerContinuationCap. self [CapabilitySliceBase.])
  feature-name: 'compiler-continuation-capability
  slice-name:   'compiler.continuation
  .contract:    CompilerContinuationContract)

(define-type CompilerRecurrentKvContract
  (.mix (Record kv-pool?:           [ProcedureType]
                make-initial-paged: [ProcedureType]
                state-fork:         [ProcedureType]
                state-append-token: [ProcedureType]
                state-reclaim!:     [ProcedureType]
                state-tokens:       [ProcedureType]
                kv-pool-stats:      [ProcedureType])
        CapabilitySliceContract))

(.def (CompilerRecurrentKvCap. self [CapabilitySliceBase.])
  feature-name: 'compiler-recurrent-kv-capability
  slice-name:   'compiler.recurrent-kv
  .contract:    CompilerRecurrentKvContract)

;; ── 2. Prototype Constructors & Predicates (`.mix` Derivation) ─────────────

(def (%require-cap-provider-id! who id)
  (unless (and (symbol? id) (fx> (string-length (symbol->string id)) 0))
    (error who "provider-id must be non-empty symbol" id)))

(def (%require-cap-procs! who procs)
  (for-each
    (lambda (p)
      (unless (procedure? p)
        (error who "capability handler slot must be a procedure" p)))
    procs))

(def (make-compiler-batch-exec-capability
       (id : :symbol) %ctx-create %ctx-destroy! %reset! %push-unmasked! %push! %exec! %result-token)
  (%require-cap-provider-id! "make-compiler-batch-exec-capability" id)
  (%require-cap-procs! "make-compiler-batch-exec-capability"
                       (list %ctx-create %ctx-destroy! %reset! %push-unmasked! %push! %exec! %result-token))
  (.mix (.o provider-id:    id
            registered?:    #t
            ctx-create:     %ctx-create
            ctx-destroy!:   %ctx-destroy!
            reset!:         %reset!
            push-unmasked!: %push-unmasked!
            push!:          %push!
            exec!:          %exec!
            result-token:   %result-token)
        CompilerBatchExecCap.))

(def (compiler-batch-exec-capability? x) => :boolean
  (capability-slice-instance? x CompilerBatchExecCap.))

(def (make-compiler-bitset-capability (id : :symbol) %create %allow! %destroy!)
  (%require-cap-provider-id! "make-compiler-bitset-capability" id)
  (%require-cap-procs! "make-compiler-bitset-capability" (list %create %allow! %destroy!))
  (.mix (.o provider-id: id
            registered?: #t
            create:      %create
            allow!:      %allow!
            destroy!:    %destroy!)
        CompilerBitsetCap.))

(def (compiler-bitset-capability? x) => :boolean
  (capability-slice-instance? x CompilerBitsetCap.))

(def (make-compiler-metal-eval-capability
       (id : :symbol) %avail %reset-w %healthy %comp-us %base-us %cand-us %eval-0ulp)
  (%require-cap-provider-id! "make-compiler-metal-eval-capability" id)
  (%require-cap-procs! "make-compiler-metal-eval-capability"
                       (list %avail %reset-w %healthy %comp-us %base-us %cand-us %eval-0ulp))
  (.mix (.o provider-id:          id
            registered?:          #t
            metal-available:      %avail
            reset-worker!:        %reset-w
            is-healthy:           %healthy
            last-compile-us:      %comp-us
            last-baseline-us:     %base-us
            last-candidate-us:    %cand-us
            eval-candidate-0ulp!: %eval-0ulp)
        CompilerMetalEvalCap.))

(def (compiler-metal-eval-capability? x) => :boolean
  (capability-slice-instance? x CompilerMetalEvalCap.))

(def (make-compiler-continuation-capability (id : :symbol) %reset-thunk %backtrack! %backtrack-effect?)
  (%require-cap-provider-id! "make-compiler-continuation-capability" id)
  (%require-cap-procs! "make-compiler-continuation-capability"
                       (list %reset-thunk %backtrack! %backtrack-effect?))
  (.mix (.o provider-id:       id
            registered?:       #t
            reset-thunk:       %reset-thunk
            backtrack!:        %backtrack!
            backtrack-effect?: %backtrack-effect?)
        CompilerContinuationCap.))

(def (compiler-continuation-capability? x) => :boolean
  (capability-slice-instance? x CompilerContinuationCap.))

(def (make-compiler-recurrent-kv-capability
       (id : :symbol) %kv-pool? %make-init %fork %append %reclaim! %tokens %stats)
  (%require-cap-provider-id! "make-compiler-recurrent-kv-capability" id)
  (%require-cap-procs! "make-compiler-recurrent-kv-capability"
                       (list %kv-pool? %make-init %fork %append %reclaim! %tokens %stats))
  (.mix (.o provider-id:        id
            registered?:        #t
            kv-pool?:           %kv-pool?
            make-initial-paged: %make-init
            state-fork:         %fork
            state-append-token: %append
            state-reclaim!:     %reclaim!
            state-tokens:       %tokens
            kv-pool-stats:      %stats)
        CompilerRecurrentKvCap.))

(def (compiler-recurrent-kv-capability? x) => :boolean
  (capability-slice-instance? x CompilerRecurrentKvCap.))

;; ── 3. Wait-Free Registry & Scoped Override Facade ─────────────────────────

(def (register-compiler-batch-exec-capability! cap)
  (unless (compiler-batch-exec-capability? cap)
    (error "register-compiler-batch-exec-capability!: invalid CompilerBatchExecCap."))
  (register-capability-slice! 'compiler.batch-exec cap))
(def (unregister-compiler-batch-exec-capability!)
  (unregister-capability-slice! 'compiler.batch-exec))
(def (active-compiler-batch-exec-capability)
  (active-capability-slice 'compiler.batch-exec))
(def (with-compiler-batch-exec-capability cap thunk)
  (unless (and (compiler-batch-exec-capability? cap) (procedure? thunk))
    (error "with-compiler-batch-exec-capability: invalid capability or thunk"))
  (with-capability-slice 'compiler.batch-exec cap thunk))

(def (register-compiler-bitset-capability! cap)
  (unless (compiler-bitset-capability? cap)
    (error "register-compiler-bitset-capability!: invalid CompilerBitsetCap."))
  (register-capability-slice! 'compiler.bitset cap))
(def (unregister-compiler-bitset-capability!)
  (unregister-capability-slice! 'compiler.bitset))
(def (active-compiler-bitset-capability)
  (active-capability-slice 'compiler.bitset))
(def (with-compiler-bitset-capability cap thunk)
  (unless (and (compiler-bitset-capability? cap) (procedure? thunk))
    (error "with-compiler-bitset-capability: invalid capability or thunk"))
  (with-capability-slice 'compiler.bitset cap thunk))

(def (register-compiler-metal-eval-capability! cap)
  (unless (compiler-metal-eval-capability? cap)
    (error "register-compiler-metal-eval-capability!: invalid CompilerMetalEvalCap."))
  (register-capability-slice! 'compiler.metal-eval cap))
(def (unregister-compiler-metal-eval-capability!)
  (unregister-capability-slice! 'compiler.metal-eval))
(def (active-compiler-metal-eval-capability)
  (active-capability-slice 'compiler.metal-eval))
(def (with-compiler-metal-eval-capability cap thunk)
  (unless (and (compiler-metal-eval-capability? cap) (procedure? thunk))
    (error "with-compiler-metal-eval-capability: invalid capability or thunk"))
  (with-capability-slice 'compiler.metal-eval cap thunk))

(def (register-compiler-continuation-capability! cap)
  (unless (compiler-continuation-capability? cap)
    (error "register-compiler-continuation-capability!: invalid CompilerContinuationCap."))
  (register-capability-slice! 'compiler.continuation cap))
(def (unregister-compiler-continuation-capability!)
  (unregister-capability-slice! 'compiler.continuation))
(def (active-compiler-continuation-capability)
  (active-capability-slice 'compiler.continuation))
(def (with-compiler-continuation-capability cap thunk)
  (unless (and (compiler-continuation-capability? cap) (procedure? thunk))
    (error "with-compiler-continuation-capability: invalid capability or thunk"))
  (with-capability-slice 'compiler.continuation cap thunk))

(def (register-compiler-recurrent-kv-capability! cap)
  (unless (compiler-recurrent-kv-capability? cap)
    (error "register-compiler-recurrent-kv-capability!: invalid CompilerRecurrentKvCap."))
  (register-capability-slice! 'compiler.recurrent-kv cap))
(def (unregister-compiler-recurrent-kv-capability!)
  (unregister-capability-slice! 'compiler.recurrent-kv))
(def (active-compiler-recurrent-kv-capability)
  (active-capability-slice 'compiler.recurrent-kv))
(def (with-compiler-recurrent-kv-capability cap thunk)
  (unless (and (compiler-recurrent-kv-capability? cap) (procedure? thunk))
    (error "with-compiler-recurrent-kv-capability: invalid capability or thunk"))
  (with-capability-slice 'compiler.recurrent-kv cap thunk))

;; ── 4. Fail-Closed Predicates, Handle Type & CLOS-MOP Blind Ops ────────────

(def (compiler-cap-kv-pool? x) => :boolean
  (predicate-capability-slice? 'compiler.recurrent-kv 'kv-pool? x))

(def (compiler-cap-backtrack-effect? x) => :boolean
  (predicate-capability-slice? 'compiler.continuation 'backtrack-effect? x))

(def CompilerKvPoolHandleType
  (make-capability-handle-type
    'kontinuum.std.contracts.compiler-kv-pool-handle
    'compiler.recurrent-kv
    'kv-pool?))

(def (compiler-cap-batch-ctx-create model max-batch max-seq-len)
  (unless (and (fixnum? max-batch) (fx> max-batch 0)
               (fixnum? max-seq-len) (fx> max-seq-len 0))
    (error "compiler-cap-batch-ctx-create: max-batch and max-seq-len must be positive"
           max-batch max-seq-len))
  (invoke-capability-slice 'compiler.batch-exec 'ctx-create model max-batch max-seq-len))
(def (compiler-cap-batch-ctx-destroy! bctx)
  (invoke-capability-slice 'compiler.batch-exec 'ctx-destroy! bctx))
(def (compiler-cap-batch-reset! bctx)
  (invoke-capability-slice 'compiler.batch-exec 'reset! bctx))
(def (compiler-cap-batch-push-unmasked! bctx seq pos tok)
  (unless (and (fixnum? pos) (fx>= pos 0) (fixnum? tok) (fx>= tok 0))
    (error "compiler-cap-batch-push-unmasked!: pos and tok must be non-negative" pos tok))
  (invoke-capability-slice 'compiler.batch-exec 'push-unmasked! bctx seq pos tok))
(def (compiler-cap-batch-push! bctx seq pos tok mask)
  (unless (and (fixnum? pos) (fx>= pos 0) (fixnum? tok) (fx>= tok 0))
    (error "compiler-cap-batch-push!: pos and tok must be non-negative" pos tok))
  (invoke-capability-slice 'compiler.batch-exec 'push! bctx seq pos tok mask))
(def (compiler-cap-batch-exec! model bctx det-flag)
  (invoke-capability-slice 'compiler.batch-exec 'exec! model bctx det-flag))
(def (compiler-cap-batch-result-token bctx idx)
  (unless (and (fixnum? idx) (fx>= idx 0))
    (error "compiler-cap-batch-result-token: idx must be non-negative" idx))
  (invoke-capability-slice 'compiler.batch-exec 'result-token bctx idx))

(def (compiler-cap-bitset-create vocab-size)
  (unless (and (fixnum? vocab-size) (fx> vocab-size 0))
    (error "compiler-cap-bitset-create: vocab-size must be positive" vocab-size))
  (invoke-capability-slice 'compiler.bitset 'create vocab-size))
(def (compiler-cap-bitset-allow! bs tok)
  (unless (and (fixnum? tok) (fx>= tok 0))
    (error "compiler-cap-bitset-allow!: tok must be non-negative" tok))
  (invoke-capability-slice 'compiler.bitset 'allow! bs tok))
(def (compiler-cap-bitset-destroy! bs)
  (invoke-capability-slice 'compiler.bitset 'destroy! bs))

(def (compiler-cap-metal-available)
  (invoke-capability-slice 'compiler.metal-eval 'metal-available))
(def (compiler-cap-metal-eval-reset-worker!)
  (invoke-capability-slice 'compiler.metal-eval 'reset-worker!))
(def (compiler-cap-metal-eval-is-healthy)
  (invoke-capability-slice 'compiler.metal-eval 'is-healthy))
(def (compiler-cap-metal-eval-last-compile-us)
  (invoke-capability-slice 'compiler.metal-eval 'last-compile-us))
(def (compiler-cap-metal-eval-last-baseline-us)
  (invoke-capability-slice 'compiler.metal-eval 'last-baseline-us))
(def (compiler-cap-metal-eval-last-candidate-us)
  (invoke-capability-slice 'compiler.metal-eval 'last-candidate-us))
(def (compiler-cap-metal-eval-candidate-0ulp! op-kind msl-source fn-name dim batch-size)
  (unless (and (symbol? op-kind)
               (string? msl-source) (fx> (string-length msl-source) 0)
               (string? fn-name) (fx> (string-length fn-name) 0)
               (fixnum? dim) (fx> dim 0)
               (fixnum? batch-size) (fx> batch-size 0))
    (error "compiler-cap-metal-eval-candidate-0ulp!: invalid candidate parameters"
           op-kind fn-name dim batch-size))
  (invoke-capability-slice 'compiler.metal-eval 'eval-candidate-0ulp!
                           op-kind msl-source fn-name dim batch-size))

(def (compiler-cap-reset-thunk (thunk : :procedure))
  (invoke-capability-slice 'compiler.continuation 'reset-thunk thunk))

(defrules compiler-cap-reset ()
  ((_ body ...) (compiler-cap-reset-thunk (lambda () body ...))))

(def (compiler-cap-backtrack! reason)
  (invoke-capability-slice 'compiler.continuation 'backtrack! reason))

(def (compiler-cap-make-initial-paged-state pool)
  (invoke-capability-slice 'compiler.recurrent-kv 'make-initial-paged pool))
(def (compiler-cap-state-fork st)
  (invoke-capability-slice 'compiler.recurrent-kv 'state-fork st))
(def (compiler-cap-state-append-token st tok)
  (unless (or (and (fixnum? tok) (fx>= tok 0))
              (and (string? tok) (fx> (string-length tok) 0)))
    (error "compiler-cap-state-append-token: tok must be non-negative fixnum or non-empty string" tok))
  (invoke-capability-slice 'compiler.recurrent-kv 'state-append-token st tok))
(def (compiler-cap-state-reclaim! st)
  (invoke-capability-slice 'compiler.recurrent-kv 'state-reclaim! st))
(def (compiler-cap-state-tokens st)
  (invoke-capability-slice 'compiler.recurrent-kv 'state-tokens st))
(def (compiler-cap-kv-pool-stats pool)
  (invoke-capability-slice 'compiler.recurrent-kv 'kv-pool-stats pool))

;; Eagerly materialize module-level contracts & prototypes for race-free concurrent reads.
(for-each force-object
          (list CompilerBatchExecContract    CompilerBatchExecCap.
                CompilerBitsetContract       CompilerBitsetCap.
                CompilerMetalEvalContract    CompilerMetalEvalCap.
                CompilerContinuationContract CompilerContinuationCap.
                CompilerRecurrentKvContract  CompilerRecurrentKvCap.
                CompilerKvPoolHandleType))
