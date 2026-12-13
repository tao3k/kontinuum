;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 Orthogonal Multi-Slice Blind Substrate Capability Registry
;;; (`std/contracts/substrate-capability.ss`).
;;;
;;; Inverts every `kernel/substrate -> runtime` dependency edge through five
;;; orthogonal, independently-registrable Tier-1 capability slices (Lean 4
;;; Theorems 59, 60 & 61):
;;;   1. `host`   — registered by `runtime/substrate-bridge/host-os-probe.ss`
;;;   2. `arena`  — registered by `runtime/emmu-kv/emmu-arena-runtime.ss`
;;;   3. `ring`   — registered by `runtime/emmu-kv/epoch-continuation-ring.ss`
;;;   4. `engine` — registered by `runtime/inference-engine/engine-runtime.ss`
;;;   5. `plas`   — registered by `runtime/emmu-kv/container-lineage-ops.ss`
;;;
;;; Registering any slice leaves all other slices bitwise untouched.
;;; Unregistered slice invocations fail closed with an explicit error; handle
;;; predicates return `#f` safely when unregistered.
;;;
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import :std/sync/spinlock)

(export
  ;; Slice structs
  (struct-out substrate-host-capability)
  (struct-out substrate-arena-capability)
  (struct-out substrate-ring-capability)
  (struct-out substrate-engine-capability)
  (struct-out substrate-plas-capability)
  ;; Registration & scoped override parameters
  register-substrate-host-capability!
  unregister-substrate-host-capability!
  current-substrate-host-capability
  active-substrate-host-capability
  with-substrate-host-capability
  register-substrate-arena-capability!
  unregister-substrate-arena-capability!
  current-substrate-arena-capability
  active-substrate-arena-capability
  with-substrate-arena-capability
  register-substrate-ring-capability!
  unregister-substrate-ring-capability!
  current-substrate-ring-capability
  active-substrate-ring-capability
  with-substrate-ring-capability
  register-substrate-engine-capability!
  unregister-substrate-engine-capability!
  current-substrate-engine-capability
  active-substrate-engine-capability
  with-substrate-engine-capability
  register-substrate-plas-capability!
  unregister-substrate-plas-capability!
  current-substrate-plas-capability
  active-substrate-plas-capability
  with-substrate-plas-capability
  ;; Fail-closed handle predicates
  substrate-cap-arena?
  substrate-cap-seq?
  substrate-cap-ring?
  ;; Host slice blind ops
  substrate-cap-host-backend-kind
  substrate-cap-host-hw-pcore-count
  substrate-cap-host-hw-ecore-count
  substrate-cap-host-hw-total-cores
  substrate-cap-host-hw-ram-mb
  substrate-cap-host-hw-cacheline-bytes
  substrate-cap-host-hw-l2-cache-kb
  substrate-cap-host-process-rss-kb
  ;; Arena / Slab / Seq slice blind ops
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
  ;; Epoch Ring slice blind ops
  substrate-cap-ring-create
  substrate-cap-ring-destroy!
  substrate-cap-ring-enqueue!
  substrate-cap-ring-dequeue-checksum!
  substrate-cap-ring-fence-epoch!
  substrate-cap-ring-current-epoch
  substrate-cap-ring-bench
  ;; Engine / Model / Decode slice blind ops
  substrate-cap-backend-available
  substrate-cap-model-create
  substrate-cap-model-destroy!
  substrate-cap-model-kv-block-bytes
  substrate-cap-decode-ctx-create
  substrate-cap-decode-ctx-destroy!
  substrate-cap-model-decode-step!
  ;; PLAS slice blind ops
  substrate-cap-plas-bench-vs-fifo-x100)

(declare (block) (standard-bindings) (extended-bindings))

;; ── Five Orthogonal Slice Capability Structs ───────────────────────────────

(defstruct substrate-host-capability
  ((id                  : :symbol)
   (backend-kind-fn     : :t)
   (pcore-count-fn      : :t)
   (ecore-count-fn      : :t)
   (total-cores-fn      : :t)
   (ram-mb-fn           : :t)
   (cacheline-bytes-fn  : :t)
   (l2-cache-kb-fn      : :t)
   (process-rss-kb-fn   : :t))
  transparent: #t
  final: #t)

(defstruct substrate-arena-capability
  ((id                        : :symbol)
   (arena?-fn                 : :t)
   (seq?-fn                   : :t)
   (arena-create-fn           : :t)
   (arena-destroy!-fn         : :t)
   (slab-alloc!-fn            : :t)
   (slab-retain!-fn           : :t)
   (slab-release!-fn          : :t)
   (slab-set-tier!-fn         : :t)
   (slab-get-tier-fn          : :t)
   (slab-set-state-kind!-fn   : :t)
   (slab-get-state-kind-fn    : :t)
   (arena-live-blocks-fn      : :t)
   (arena-peak-live-blocks-fn : :t)
   (arena-cow-copy-blocks-fn  : :t)
   (arena-cow-copy-bytes-fn   : :t)
   (seq-create-fn             : :t)
   (seq-fork-fn               : :t)
   (seq-block-count-fn        : :t)
   (seq-release-all!-fn       : :t)
   (seq-append-new-block!-fn  : :t)
   (seq-ensure-writable-fn    : :t)
   (arena-bench-cow-ops-fn    : :t))
  transparent: #t
  final: #t)

(defstruct substrate-ring-capability
  ((id                     : :symbol)
   (ring?-fn               : :t)
   (ring-create-fn         : :t)
   (ring-destroy!-fn       : :t)
   (ring-enqueue!-fn       : :t)
   (ring-dequeue-chk!-fn   : :t)
   (ring-fence-epoch!-fn   : :t)
   (ring-current-epoch-fn  : :t)
   (ring-bench-fn          : :t))
  transparent: #t
  final: #t)

(defstruct substrate-engine-capability
  ((id                     : :symbol)
   (backend-available-fn   : :t)
   (model-create-fn        : :t)
   (model-destroy!-fn      : :t)
   (model-kv-block-bytes-fn : :t)
   (decode-ctx-create-fn   : :t)
   (decode-ctx-destroy!-fn : :t)
   (model-decode-step!-fn  : :t))
  transparent: #t
  final: #t)

(defstruct substrate-plas-capability
  ((id                     : :symbol)
   (plas-bench-fn          : :t))
  transparent: #t
  final: #t)

;; ── Independent Spinlock Slots & Scoped Parameters (Theorem 61) ────────────

(def *substrate-cap-lock* (SpinLock))
(def *registered-substrate-host*   #f)
(def *registered-substrate-arena*  #f)
(def *registered-substrate-ring*   #f)
(def *registered-substrate-engine* #f)
(def *registered-substrate-plas*   #f)

(def current-substrate-host-capability   (make-parameter #f))
(def current-substrate-arena-capability  (make-parameter #f))
(def current-substrate-ring-capability   (make-parameter #f))
(def current-substrate-engine-capability (make-parameter #f))
(def current-substrate-plas-capability   (make-parameter #f))

(def (register-substrate-host-capability! (cap : substrate-host-capability))
  (with-spin-lock *substrate-cap-lock* (lambda () (set! *registered-substrate-host* cap)))
  cap)

(def (unregister-substrate-host-capability!)
  (with-spin-lock *substrate-cap-lock* (lambda () (set! *registered-substrate-host* #f)))
  (void))

(def (active-substrate-host-capability)
  (or (current-substrate-host-capability)
      (with-spin-lock *substrate-cap-lock* (lambda () *registered-substrate-host*))))

(def (with-substrate-host-capability (cap : substrate-host-capability) thunk)
  (parameterize ((current-substrate-host-capability cap)) (thunk)))

(def (register-substrate-arena-capability! (cap : substrate-arena-capability))
  (with-spin-lock *substrate-cap-lock* (lambda () (set! *registered-substrate-arena* cap)))
  cap)

(def (unregister-substrate-arena-capability!)
  (with-spin-lock *substrate-cap-lock* (lambda () (set! *registered-substrate-arena* #f)))
  (void))

(def (active-substrate-arena-capability)
  (or (current-substrate-arena-capability)
      (with-spin-lock *substrate-cap-lock* (lambda () *registered-substrate-arena*))))

(def (with-substrate-arena-capability (cap : substrate-arena-capability) thunk)
  (parameterize ((current-substrate-arena-capability cap)) (thunk)))

(def (register-substrate-ring-capability! (cap : substrate-ring-capability))
  (with-spin-lock *substrate-cap-lock* (lambda () (set! *registered-substrate-ring* cap)))
  cap)

(def (unregister-substrate-ring-capability!)
  (with-spin-lock *substrate-cap-lock* (lambda () (set! *registered-substrate-ring* #f)))
  (void))

(def (active-substrate-ring-capability)
  (or (current-substrate-ring-capability)
      (with-spin-lock *substrate-cap-lock* (lambda () *registered-substrate-ring*))))

(def (with-substrate-ring-capability (cap : substrate-ring-capability) thunk)
  (parameterize ((current-substrate-ring-capability cap)) (thunk)))

(def (register-substrate-engine-capability! (cap : substrate-engine-capability))
  (with-spin-lock *substrate-cap-lock* (lambda () (set! *registered-substrate-engine* cap)))
  cap)

(def (unregister-substrate-engine-capability!)
  (with-spin-lock *substrate-cap-lock* (lambda () (set! *registered-substrate-engine* #f)))
  (void))

(def (active-substrate-engine-capability)
  (or (current-substrate-engine-capability)
      (with-spin-lock *substrate-cap-lock* (lambda () *registered-substrate-engine*))))

(def (with-substrate-engine-capability (cap : substrate-engine-capability) thunk)
  (parameterize ((current-substrate-engine-capability cap)) (thunk)))

(def (register-substrate-plas-capability! (cap : substrate-plas-capability))
  (with-spin-lock *substrate-cap-lock* (lambda () (set! *registered-substrate-plas* cap)))
  cap)

(def (unregister-substrate-plas-capability!)
  (with-spin-lock *substrate-cap-lock* (lambda () (set! *registered-substrate-plas* #f)))
  (void))

(def (active-substrate-plas-capability)
  (or (current-substrate-plas-capability)
      (with-spin-lock *substrate-cap-lock* (lambda () *registered-substrate-plas*))))

(def (with-substrate-plas-capability (cap : substrate-plas-capability) thunk)
  (parameterize ((current-substrate-plas-capability cap)) (thunk)))

;; ── Fail-Closed Require Helpers & Predicates ───────────────────────────────

(def (%req-host (op : :symbol)) => substrate-host-capability
  (let ((c (active-substrate-host-capability)))
    (unless (substrate-host-capability? c)
      (error "substrate-capability: host slice not registered" op))
    c))

(def (%req-arena (op : :symbol)) => substrate-arena-capability
  (let ((c (active-substrate-arena-capability)))
    (unless (substrate-arena-capability? c)
      (error "substrate-capability: arena slice not registered" op))
    c))

(def (%req-ring (op : :symbol)) => substrate-ring-capability
  (let ((c (active-substrate-ring-capability)))
    (unless (substrate-ring-capability? c)
      (error "substrate-capability: ring slice not registered" op))
    c))

(def (%req-engine (op : :symbol)) => substrate-engine-capability
  (let ((c (active-substrate-engine-capability)))
    (unless (substrate-engine-capability? c)
      (error "substrate-capability: engine slice not registered" op))
    c))

(def (%req-plas (op : :symbol)) => substrate-plas-capability
  (let ((c (active-substrate-plas-capability)))
    (unless (substrate-plas-capability? c)
      (error "substrate-capability: plas slice not registered" op))
    c))

(def (substrate-cap-arena? x) => :boolean
  (let ((c (active-substrate-arena-capability)))
    (and (substrate-arena-capability? c)
         (procedure? (substrate-arena-capability-arena?-fn c))
         (and ((substrate-arena-capability-arena?-fn c) x) #t))))

(def (substrate-cap-seq? x) => :boolean
  (let ((c (active-substrate-arena-capability)))
    (and (substrate-arena-capability? c)
         (procedure? (substrate-arena-capability-seq?-fn c))
         (and ((substrate-arena-capability-seq?-fn c) x) #t))))

(def (substrate-cap-ring? x) => :boolean
  (let ((c (active-substrate-ring-capability)))
    (and (substrate-ring-capability? c)
         (procedure? (substrate-ring-capability-ring?-fn c))
         (and ((substrate-ring-capability-ring?-fn c) x) #t))))

;; ── Host Slice Blind Dispatchers ───────────────────────────────────────────

(def (substrate-cap-host-backend-kind)
  ((substrate-host-capability-backend-kind-fn (%req-host 'host-backend-kind))))
(def (substrate-cap-host-hw-pcore-count)
  ((substrate-host-capability-pcore-count-fn (%req-host 'host-hw-pcore-count))))
(def (substrate-cap-host-hw-ecore-count)
  ((substrate-host-capability-ecore-count-fn (%req-host 'host-hw-ecore-count))))
(def (substrate-cap-host-hw-total-cores)
  ((substrate-host-capability-total-cores-fn (%req-host 'host-hw-total-cores))))
(def (substrate-cap-host-hw-ram-mb)
  ((substrate-host-capability-ram-mb-fn (%req-host 'host-hw-ram-mb))))
(def (substrate-cap-host-hw-cacheline-bytes)
  ((substrate-host-capability-cacheline-bytes-fn (%req-host 'host-hw-cacheline-bytes))))
(def (substrate-cap-host-hw-l2-cache-kb)
  ((substrate-host-capability-l2-cache-kb-fn (%req-host 'host-hw-l2-cache-kb))))
(def (substrate-cap-host-process-rss-kb)
  ((substrate-host-capability-process-rss-kb-fn (%req-host 'host-process-rss-kb))))

;; ── Arena / Slab / Seq Slice Blind Dispatchers ─────────────────────────────

(def (substrate-cap-arena-create (max-blocks : :fixnum) (bytes-per-block : :fixnum))
  ((substrate-arena-capability-arena-create-fn (%req-arena 'arena-create)) max-blocks bytes-per-block))
(def (substrate-cap-arena-destroy! arena)
  ((substrate-arena-capability-arena-destroy!-fn (%req-arena 'arena-destroy!)) arena))
(def (substrate-cap-slab-alloc! arena)
  ((substrate-arena-capability-slab-alloc!-fn (%req-arena 'slab-alloc!)) arena))
(def (substrate-cap-slab-retain! arena (block-id : :fixnum))
  ((substrate-arena-capability-slab-retain!-fn (%req-arena 'slab-retain!)) arena block-id))
(def (substrate-cap-slab-release! arena (block-id : :fixnum))
  ((substrate-arena-capability-slab-release!-fn (%req-arena 'slab-release!)) arena block-id))
(def (substrate-cap-slab-set-tier! arena (block-id : :fixnum) (tier-code : :fixnum))
  ((substrate-arena-capability-slab-set-tier!-fn (%req-arena 'slab-set-tier!)) arena block-id tier-code))
(def (substrate-cap-slab-get-tier arena (block-id : :fixnum))
  ((substrate-arena-capability-slab-get-tier-fn (%req-arena 'slab-get-tier)) arena block-id))
(def (substrate-cap-slab-set-state-kind! arena (block-id : :fixnum) (state-kind : :fixnum))
  ((substrate-arena-capability-slab-set-state-kind!-fn (%req-arena 'slab-set-state-kind!)) arena block-id state-kind))
(def (substrate-cap-slab-get-state-kind arena (block-id : :fixnum))
  ((substrate-arena-capability-slab-get-state-kind-fn (%req-arena 'slab-get-state-kind)) arena block-id))
(def (substrate-cap-arena-live-blocks arena)
  ((substrate-arena-capability-arena-live-blocks-fn (%req-arena 'arena-live-blocks)) arena))
(def (substrate-cap-arena-peak-live-blocks arena)
  ((substrate-arena-capability-arena-peak-live-blocks-fn (%req-arena 'arena-peak-live-blocks)) arena))
(def (substrate-cap-arena-cow-copy-blocks arena)
  ((substrate-arena-capability-arena-cow-copy-blocks-fn (%req-arena 'arena-cow-copy-blocks)) arena))
(def (substrate-cap-arena-cow-copy-bytes arena)
  ((substrate-arena-capability-arena-cow-copy-bytes-fn (%req-arena 'arena-cow-copy-bytes)) arena))
(def (substrate-cap-seq-create arena (max-blocks : :fixnum))
  ((substrate-arena-capability-seq-create-fn (%req-arena 'seq-create)) arena max-blocks))
(def (substrate-cap-seq-fork parent-seq)
  ((substrate-arena-capability-seq-fork-fn (%req-arena 'seq-fork)) parent-seq))
(def (substrate-cap-seq-block-count seq)
  ((substrate-arena-capability-seq-block-count-fn (%req-arena 'seq-block-count)) seq))
(def (substrate-cap-seq-release-all! seq)
  ((substrate-arena-capability-seq-release-all!-fn (%req-arena 'seq-release-all!)) seq))
(def (substrate-cap-seq-append-new-block! seq)
  ((substrate-arena-capability-seq-append-new-block!-fn (%req-arena 'seq-append-new-block!)) seq))
(def (substrate-cap-seq-ensure-writable-block! seq (idx : :fixnum))
  ((substrate-arena-capability-seq-ensure-writable-fn (%req-arena 'seq-ensure-writable-block!)) seq idx))
(def (substrate-cap-arena-bench-cow-ops (ops : :fixnum))
  ((substrate-arena-capability-arena-bench-cow-ops-fn (%req-arena 'arena-bench-cow-ops)) ops))

;; ── Epoch Ring Slice Blind Dispatchers ─────────────────────────────────────

(def (substrate-cap-ring-create (capacity : :fixnum))
  ((substrate-ring-capability-ring-create-fn (%req-ring 'ring-create)) capacity))
(def (substrate-cap-ring-destroy! ring)
  ((substrate-ring-capability-ring-destroy!-fn (%req-ring 'ring-destroy!)) ring))
(def (substrate-cap-ring-enqueue! ring (opcode : :integer) (cont-id : :integer) (block-id : :integer))
  ((substrate-ring-capability-ring-enqueue!-fn (%req-ring 'ring-enqueue!)) ring opcode cont-id block-id))
(def (substrate-cap-ring-dequeue-checksum! ring)
  ((substrate-ring-capability-ring-dequeue-chk!-fn (%req-ring 'ring-dequeue-checksum!)) ring))
(def (substrate-cap-ring-fence-epoch! ring)
  ((substrate-ring-capability-ring-fence-epoch!-fn (%req-ring 'ring-fence-epoch!)) ring))
(def (substrate-cap-ring-current-epoch ring)
  ((substrate-ring-capability-ring-current-epoch-fn (%req-ring 'ring-current-epoch)) ring))
(def (substrate-cap-ring-bench (ops : :fixnum))
  ((substrate-ring-capability-ring-bench-fn (%req-ring 'ring-bench)) ops))

;; ── Engine / Model / Decode Slice Blind Dispatchers ────────────────────────

(def (substrate-cap-backend-available (name : :string))
  ((substrate-engine-capability-backend-available-fn (%req-engine 'backend-available)) name))
(def (substrate-cap-model-create n-layers hidden-dim n-heads n-kv-heads ffn-dim vocab-size tokens-per-block seed)
  ((substrate-engine-capability-model-create-fn (%req-engine 'model-create))
   n-layers hidden-dim n-heads n-kv-heads ffn-dim vocab-size tokens-per-block seed))
(def (substrate-cap-model-destroy! model)
  ((substrate-engine-capability-model-destroy!-fn (%req-engine 'model-destroy!)) model))
(def (substrate-cap-model-kv-block-bytes model)
  ((substrate-engine-capability-model-kv-block-bytes-fn (%req-engine 'model-kv-block-bytes)) model))
(def (substrate-cap-decode-ctx-create model (max-seq-len : :fixnum))
  ((substrate-engine-capability-decode-ctx-create-fn (%req-engine 'decode-ctx-create)) model max-seq-len))
(def (substrate-cap-decode-ctx-destroy! ctx)
  ((substrate-engine-capability-decode-ctx-destroy!-fn (%req-engine 'decode-ctx-destroy!)) ctx))
(def (substrate-cap-model-decode-step! model ctx seq (pos : :fixnum) (token-id : :fixnum) (allowed-mask-lo : :integer))
  ((substrate-engine-capability-model-decode-step!-fn (%req-engine 'model-decode-step!))
   model ctx seq pos token-id allowed-mask-lo))

;; ── PLAS Slice Blind Dispatchers ───────────────────────────────────────────

(def (substrate-cap-plas-bench-vs-fifo-x100 (n-mono : :fixnum) (n-short : :fixnum) (budget : :fixnum))
  ((substrate-plas-capability-plas-bench-fn (%req-plas 'plas-bench-vs-fifo-x100))
   n-mono n-short budget))
