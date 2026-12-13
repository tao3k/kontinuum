;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Orthogonal 5-Slice Blind Substrate Capability Protocol
;;; (`std/contracts/substrate-capability.ss`).
;;;
;;; Built natively on `:tao3k/kontinuum/std/contracts/capability-mop`
;;; (open POO prototypes inheriting `CapabilitySliceBase.` / `ContractProtocolMixin.`,
;;; `:clan/poo/type` `Record` `ProcedureType` contracts enforced via CLOS
;;; `contract-and`, wait-free atomic persistent-map registry, and open CLOS
;;; `capability-invoke` / `capability-predicate?` generics; Lean 4 Theorems 59-61, 65).
;;;
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import (only-in :clan/poo/object .def .o .mix)
        (only-in :clan/poo/type define-type Record)
        "types.ss"
        "capability-mop.ss")

(export
  ;; POO Capability Slice Prototypes & Checked Record Contracts
  SubstrateHostContract   SubstrateHostCap.
  SubstrateArenaContract  SubstrateArenaCap.
  SubstrateRingContract   SubstrateRingCap.
  SubstrateEngineContract SubstrateEngineCap.
  SubstratePlasContract   SubstratePlasCap.
  ;; Prototype Constructors & Predicates
  make-substrate-host-capability   substrate-host-capability?
  make-substrate-arena-capability  substrate-arena-capability?
  make-substrate-ring-capability   substrate-ring-capability?
  make-substrate-engine-capability substrate-engine-capability?
  make-substrate-plas-capability   substrate-plas-capability?
  ;; Wait-Free Registry & Scoped Override Facade
  register-substrate-host-capability!
  unregister-substrate-host-capability!
  active-substrate-host-capability
  with-substrate-host-capability
  register-substrate-arena-capability!
  unregister-substrate-arena-capability!
  active-substrate-arena-capability
  with-substrate-arena-capability
  register-substrate-ring-capability!
  unregister-substrate-ring-capability!
  active-substrate-ring-capability
  with-substrate-ring-capability
  register-substrate-engine-capability!
  unregister-substrate-engine-capability!
  active-substrate-engine-capability
  with-substrate-engine-capability
  register-substrate-plas-capability!
  unregister-substrate-plas-capability!
  active-substrate-plas-capability
  with-substrate-plas-capability
  ;; Fail-Closed Handle Predicates
  substrate-cap-arena?
  substrate-cap-seq?
  substrate-cap-ring?
  ;; Host Slice Blind MOP Ops
  substrate-cap-host-backend-kind
  substrate-cap-host-hw-pcore-count
  substrate-cap-host-hw-ecore-count
  substrate-cap-host-hw-total-cores
  substrate-cap-host-hw-ram-mb
  substrate-cap-host-hw-cacheline-bytes
  substrate-cap-host-hw-l2-cache-kb
  substrate-cap-host-process-rss-kb
  ;; Arena / Slab / Seq Slice Blind MOP Ops
  substrate-cap-arena-create
  substrate-cap-arena-destroy!
  substrate-cap-slab-alloc!
  substrate-cap-slab-retain!
  substrate-cap-slab-release!
  substrate-cap-slab-set-tier!
  substrate-cap-slab-get-tier
  substrate-cap-slab-set-state-kind!
  substrate-cap-slab-get-state-kind
  substrate-cap-arena-live-blocks
  substrate-cap-arena-peak-live-blocks
  substrate-cap-arena-cow-copy-blocks
  substrate-cap-arena-cow-copy-bytes
  substrate-cap-seq-create
  substrate-cap-seq-fork
  substrate-cap-seq-block-count
  substrate-cap-seq-release-all!
  substrate-cap-seq-append-new-block!
  substrate-cap-seq-ensure-writable-block!
  substrate-cap-arena-bench-cow-ops
  ;; Epoch Ring Slice Blind MOP Ops
  substrate-cap-ring-create
  substrate-cap-ring-destroy!
  substrate-cap-ring-enqueue!
  substrate-cap-ring-dequeue-checksum!
  substrate-cap-ring-fence-epoch!
  substrate-cap-ring-current-epoch
  substrate-cap-ring-bench
  ;; Engine / Model / Decode Slice Blind MOP Ops
  substrate-cap-backend-available
  substrate-cap-model-create
  substrate-cap-model-destroy!
  substrate-cap-model-kv-block-bytes
  substrate-cap-decode-ctx-create
  substrate-cap-decode-ctx-destroy!
  substrate-cap-model-decode-step!
  ;; PLAS Slice Blind MOP Ops
  substrate-cap-plas-bench-vs-fifo-x100)

(declare (block) (standard-bindings) (extended-bindings))

;; ── 1. Typed POO Record Contracts & Open Capability Prototypes ─────────────

(define-type SubstrateHostContract
  (.mix (Record backend-kind:    [ProcedureType]
                pcore-count:     [ProcedureType]
                ecore-count:     [ProcedureType]
                total-cores:     [ProcedureType]
                ram-mb:          [ProcedureType]
                cacheline-bytes: [ProcedureType]
                l2-cache-kb:     [ProcedureType]
                process-rss-kb:  [ProcedureType])
        CapabilitySliceContract))

(.def (SubstrateHostCap. self [CapabilitySliceBase.])
  feature-name: 'substrate-host-capability
  slice-name:   'substrate.host
  .contract:    SubstrateHostContract)

(define-type SubstrateArenaContract
  (.mix (Record arena?:                  [ProcedureType]
                seq?:                    [ProcedureType]
                arena-create:            [ProcedureType]
                arena-destroy!:          [ProcedureType]
                slab-alloc!:             [ProcedureType]
                slab-retain!:            [ProcedureType]
                slab-release!:           [ProcedureType]
                slab-set-tier!:          [ProcedureType]
                slab-get-tier:           [ProcedureType]
                slab-set-state-kind!:    [ProcedureType]
                slab-get-state-kind:     [ProcedureType]
                arena-live-blocks:       [ProcedureType]
                arena-peak-live-blocks:  [ProcedureType]
                arena-cow-copy-blocks:   [ProcedureType]
                arena-cow-copy-bytes:    [ProcedureType]
                seq-create:              [ProcedureType]
                seq-fork:                [ProcedureType]
                seq-block-count:         [ProcedureType]
                seq-release-all!:        [ProcedureType]
                seq-append-new-block!:   [ProcedureType]
                seq-ensure-writable!:    [ProcedureType]
                arena-bench-cow-ops:     [ProcedureType])
        CapabilitySliceContract))

(.def (SubstrateArenaCap. self [CapabilitySliceBase.])
  feature-name: 'substrate-arena-capability
  slice-name:   'substrate.arena
  .contract:    SubstrateArenaContract)

(define-type SubstrateRingContract
  (.mix (Record ring?:             [ProcedureType]
                ring-create:       [ProcedureType]
                ring-destroy!:     [ProcedureType]
                ring-enqueue!:     [ProcedureType]
                ring-dequeue-chk!: [ProcedureType]
                ring-fence-epoch!: [ProcedureType]
                ring-current-epoch: [ProcedureType]
                ring-bench:        [ProcedureType])
        CapabilitySliceContract))

(.def (SubstrateRingCap. self [CapabilitySliceBase.])
  feature-name: 'substrate-ring-capability
  slice-name:   'substrate.ring
  .contract:    SubstrateRingContract)

(define-type SubstrateEngineContract
  (.mix (Record backend-available:    [ProcedureType]
                model-create:         [ProcedureType]
                model-destroy!:       [ProcedureType]
                model-kv-block-bytes: [ProcedureType]
                decode-ctx-create:    [ProcedureType]
                decode-ctx-destroy!:  [ProcedureType]
                model-decode-step!:   [ProcedureType])
        CapabilitySliceContract))

(.def (SubstrateEngineCap. self [CapabilitySliceBase.])
  feature-name: 'substrate-engine-capability
  slice-name:   'substrate.engine
  .contract:    SubstrateEngineContract)

(define-type SubstratePlasContract
  (.mix (Record plas-bench-vs-fifo-x100: [ProcedureType])
        CapabilitySliceContract))

(.def (SubstratePlasCap. self [CapabilitySliceBase.])
  feature-name: 'substrate-plas-capability
  slice-name:   'substrate.plas
  .contract:    SubstratePlasContract)

;; ── 2. Prototype Constructors & Predicates (`.mix` Derivation) ─────────────

(def (make-substrate-host-capability
       (id : :symbol) %backend-kind %pcore %ecore %total %ram %cl %l2 %rss)
  (.mix (.o provider-id:     id
            registered?:     #t
            backend-kind:    %backend-kind
            pcore-count:     %pcore
            ecore-count:     %ecore
            total-cores:     %total
            ram-mb:          %ram
            cacheline-bytes: %cl
            l2-cache-kb:     %l2
            process-rss-kb:  %rss)
        SubstrateHostCap.))

(def (substrate-host-capability? x) => :boolean
  (capability-slice-instance? x SubstrateHostCap.))

(def (make-substrate-arena-capability
       (id : :symbol) %arena? %seq? %a-create %a-destroy
       %s-alloc %s-retain %s-release %s-set-tier %s-get-tier %s-set-kind %s-get-kind
       %live %peak %cow-b %cow-bytes
       %sq-create %sq-fork %sq-count %sq-release %sq-append %sq-writable %bench-cow)
  (.mix (.o provider-id:            id
            registered?:            #t
            arena?:                 %arena?
            seq?:                   %seq?
            arena-create:           %a-create
            arena-destroy!:         %a-destroy
            slab-alloc!:            %s-alloc
            slab-retain!:           %s-retain
            slab-release!:          %s-release
            slab-set-tier!:         %s-set-tier
            slab-get-tier:          %s-get-tier
            slab-set-state-kind!:   %s-set-kind
            slab-get-state-kind:    %s-get-kind
            arena-live-blocks:      %live
            arena-peak-live-blocks: %peak
            arena-cow-copy-blocks:  %cow-b
            arena-cow-copy-bytes:   %cow-bytes
            seq-create:             %sq-create
            seq-fork:               %sq-fork
            seq-block-count:        %sq-count
            seq-release-all!:       %sq-release
            seq-append-new-block!:  %sq-append
            seq-ensure-writable!:   %sq-writable
            arena-bench-cow-ops:    %bench-cow)
        SubstrateArenaCap.))

(def (substrate-arena-capability? x) => :boolean
  (capability-slice-instance? x SubstrateArenaCap.))

(def (make-substrate-ring-capability
       (id : :symbol) %ring? %r-create %r-destroy %r-enq %r-deq %r-fence %r-epoch %r-bench)
  (.mix (.o provider-id:        id
            registered?:        #t
            ring?:              %ring?
            ring-create:        %r-create
            ring-destroy!:      %r-destroy
            ring-enqueue!:      %r-enq
            ring-dequeue-chk!:  %r-deq
            ring-fence-epoch!:  %r-fence
            ring-current-epoch: %r-epoch
            ring-bench:         %r-bench)
        SubstrateRingCap.))

(def (substrate-ring-capability? x) => :boolean
  (capability-slice-instance? x SubstrateRingCap.))

(def (make-substrate-engine-capability
       (id : :symbol) %avail %m-create %m-destroy %m-kv-bytes %ctx-create %ctx-destroy %decode-step)
  (.mix (.o provider-id:          id
            registered?:          #t
            backend-available:    %avail
            model-create:         %m-create
            model-destroy!:       %m-destroy
            model-kv-block-bytes: %m-kv-bytes
            decode-ctx-create:    %ctx-create
            decode-ctx-destroy!:  %ctx-destroy
            model-decode-step!:   %decode-step)
        SubstrateEngineCap.))

(def (substrate-engine-capability? x) => :boolean
  (capability-slice-instance? x SubstrateEngineCap.))

(def (make-substrate-plas-capability (id : :symbol) %plas-bench)
  (.mix (.o provider-id:             id
            registered?:             #t
            plas-bench-vs-fifo-x100: %plas-bench)
        SubstratePlasCap.))

(def (substrate-plas-capability? x) => :boolean
  (capability-slice-instance? x SubstratePlasCap.))

;; ── 3. Wait-Free Registry & Scoped Override Facade ─────────────────────────

(def (register-substrate-host-capability! cap)   (register-capability-slice! 'substrate.host cap))
(def (unregister-substrate-host-capability!)     (unregister-capability-slice! 'substrate.host))
(def (active-substrate-host-capability)          (active-capability-slice 'substrate.host))
(def (with-substrate-host-capability cap thunk)  (with-capability-slice 'substrate.host cap thunk))

(def (register-substrate-arena-capability! cap)  (register-capability-slice! 'substrate.arena cap))
(def (unregister-substrate-arena-capability!)    (unregister-capability-slice! 'substrate.arena))
(def (active-substrate-arena-capability)         (active-capability-slice 'substrate.arena))
(def (with-substrate-arena-capability cap thunk) (with-capability-slice 'substrate.arena cap thunk))

(def (register-substrate-ring-capability! cap)   (register-capability-slice! 'substrate.ring cap))
(def (unregister-substrate-ring-capability!)     (unregister-capability-slice! 'substrate.ring))
(def (active-substrate-ring-capability)          (active-capability-slice 'substrate.ring))
(def (with-substrate-ring-capability cap thunk)  (with-capability-slice 'substrate.ring cap thunk))

(def (register-substrate-engine-capability! cap)  (register-capability-slice! 'substrate.engine cap))
(def (unregister-substrate-engine-capability!)    (unregister-capability-slice! 'substrate.engine))
(def (active-substrate-engine-capability)         (active-capability-slice 'substrate.engine))
(def (with-substrate-engine-capability cap thunk) (with-capability-slice 'substrate.engine cap thunk))

(def (register-substrate-plas-capability! cap)   (register-capability-slice! 'substrate.plas cap))
(def (unregister-substrate-plas-capability!)     (unregister-capability-slice! 'substrate.plas))
(def (active-substrate-plas-capability)          (active-capability-slice 'substrate.plas))
(def (with-substrate-plas-capability cap thunk)  (with-capability-slice 'substrate.plas cap thunk))

;; ── 4. Fail-Closed Predicates & CLOS-MOP Blind Operations ──────────────────

(def (substrate-cap-arena? x) => :boolean (predicate-capability-slice? 'substrate.arena 'arena? x))
(def (substrate-cap-seq? x)   => :boolean (predicate-capability-slice? 'substrate.arena 'seq? x))
(def (substrate-cap-ring? x)  => :boolean (predicate-capability-slice? 'substrate.ring 'ring? x))

(def (substrate-cap-host-backend-kind)    (invoke-capability-slice 'substrate.host 'backend-kind))
(def (substrate-cap-host-hw-pcore-count)  (invoke-capability-slice 'substrate.host 'pcore-count))
(def (substrate-cap-host-hw-ecore-count)  (invoke-capability-slice 'substrate.host 'ecore-count))
(def (substrate-cap-host-hw-total-cores)  (invoke-capability-slice 'substrate.host 'total-cores))
(def (substrate-cap-host-hw-ram-mb)       (invoke-capability-slice 'substrate.host 'ram-mb))
(def (substrate-cap-host-hw-cacheline-bytes) (invoke-capability-slice 'substrate.host 'cacheline-bytes))
(def (substrate-cap-host-hw-l2-cache-kb)  (invoke-capability-slice 'substrate.host 'l2-cache-kb))
(def (substrate-cap-host-process-rss-kb)  (invoke-capability-slice 'substrate.host 'process-rss-kb))

(def (substrate-cap-arena-create (max-blocks : :fixnum) (bytes-per-block : :fixnum))
  (invoke-capability-slice 'substrate.arena 'arena-create max-blocks bytes-per-block))
(def (substrate-cap-arena-destroy! arena)
  (invoke-capability-slice 'substrate.arena 'arena-destroy! arena))
(def (substrate-cap-slab-alloc! arena)
  (invoke-capability-slice 'substrate.arena 'slab-alloc! arena))
(def (substrate-cap-slab-retain! arena (block-id : :fixnum))
  (invoke-capability-slice 'substrate.arena 'slab-retain! arena block-id))
(def (substrate-cap-slab-release! arena (block-id : :fixnum))
  (invoke-capability-slice 'substrate.arena 'slab-release! arena block-id))
(def (substrate-cap-slab-set-tier! arena (block-id : :fixnum) (tier-code : :fixnum))
  (invoke-capability-slice 'substrate.arena 'slab-set-tier! arena block-id tier-code))
(def (substrate-cap-slab-get-tier arena (block-id : :fixnum))
  (invoke-capability-slice 'substrate.arena 'slab-get-tier arena block-id))
(def (substrate-cap-slab-set-state-kind! arena (block-id : :fixnum) (state-kind : :fixnum))
  (invoke-capability-slice 'substrate.arena 'slab-set-state-kind! arena block-id state-kind))
(def (substrate-cap-slab-get-state-kind arena (block-id : :fixnum))
  (invoke-capability-slice 'substrate.arena 'slab-get-state-kind arena block-id))
(def (substrate-cap-arena-live-blocks arena)
  (invoke-capability-slice 'substrate.arena 'arena-live-blocks arena))
(def (substrate-cap-arena-peak-live-blocks arena)
  (invoke-capability-slice 'substrate.arena 'arena-peak-live-blocks arena))
(def (substrate-cap-arena-cow-copy-blocks arena)
  (invoke-capability-slice 'substrate.arena 'arena-cow-copy-blocks arena))
(def (substrate-cap-arena-cow-copy-bytes arena)
  (invoke-capability-slice 'substrate.arena 'arena-cow-copy-bytes arena))
(def (substrate-cap-seq-create arena (max-blocks : :fixnum))
  (invoke-capability-slice 'substrate.arena 'seq-create arena max-blocks))
(def (substrate-cap-seq-fork parent-seq)
  (invoke-capability-slice 'substrate.arena 'seq-fork parent-seq))
(def (substrate-cap-seq-block-count seq)
  (invoke-capability-slice 'substrate.arena 'seq-block-count seq))
(def (substrate-cap-seq-release-all! seq)
  (invoke-capability-slice 'substrate.arena 'seq-release-all! seq))
(def (substrate-cap-seq-append-new-block! seq)
  (invoke-capability-slice 'substrate.arena 'seq-append-new-block! seq))
(def (substrate-cap-seq-ensure-writable-block! seq (idx : :fixnum))
  (invoke-capability-slice 'substrate.arena 'seq-ensure-writable! seq idx))
(def (substrate-cap-arena-bench-cow-ops (ops : :fixnum))
  (invoke-capability-slice 'substrate.arena 'arena-bench-cow-ops ops))

(def (substrate-cap-ring-create (capacity : :fixnum))
  (invoke-capability-slice 'substrate.ring 'ring-create capacity))
(def (substrate-cap-ring-destroy! ring)
  (invoke-capability-slice 'substrate.ring 'ring-destroy! ring))
(def (substrate-cap-ring-enqueue! ring (opcode : :integer) (cont-id : :integer) (block-id : :integer))
  (invoke-capability-slice 'substrate.ring 'ring-enqueue! ring opcode cont-id block-id))
(def (substrate-cap-ring-dequeue-checksum! ring)
  (invoke-capability-slice 'substrate.ring 'ring-dequeue-chk! ring))
(def (substrate-cap-ring-fence-epoch! ring)
  (invoke-capability-slice 'substrate.ring 'ring-fence-epoch! ring))
(def (substrate-cap-ring-current-epoch ring)
  (invoke-capability-slice 'substrate.ring 'ring-current-epoch ring))
(def (substrate-cap-ring-bench (ops : :fixnum))
  (invoke-capability-slice 'substrate.ring 'ring-bench ops))

(def (substrate-cap-backend-available (name : :string))
  (invoke-capability-slice 'substrate.engine 'backend-available name))
(def (substrate-cap-model-create n-layers hidden-dim n-heads n-kv-heads ffn-dim vocab-size tokens-per-block seed)
  (invoke-capability-slice 'substrate.engine 'model-create
                           n-layers hidden-dim n-heads n-kv-heads ffn-dim vocab-size tokens-per-block seed))
(def (substrate-cap-model-destroy! model)
  (invoke-capability-slice 'substrate.engine 'model-destroy! model))
(def (substrate-cap-model-kv-block-bytes model)
  (invoke-capability-slice 'substrate.engine 'model-kv-block-bytes model))
(def (substrate-cap-decode-ctx-create model (max-seq-len : :fixnum))
  (invoke-capability-slice 'substrate.engine 'decode-ctx-create model max-seq-len))
(def (substrate-cap-decode-ctx-destroy! ctx)
  (invoke-capability-slice 'substrate.engine 'decode-ctx-destroy! ctx))
(def (substrate-cap-model-decode-step! model ctx seq (pos : :fixnum) (token-id : :fixnum) (allowed-mask-lo : :integer))
  (invoke-capability-slice 'substrate.engine 'model-decode-step!
                           model ctx seq pos token-id allowed-mask-lo))

(def (substrate-cap-plas-bench-vs-fifo-x100 (n-mono : :fixnum) (n-short : :fixnum) (budget : :fixnum))
  (invoke-capability-slice 'substrate.plas 'plas-bench-vs-fifo-x100 n-mono n-short budget))
