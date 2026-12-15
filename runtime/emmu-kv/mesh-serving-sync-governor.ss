;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority EMMU-KV Mesh Serving Sync Governor
;;; (`runtime/emmu-kv/mesh-serving-sync-governor.ss`).
;;;
;;; Mounted under Yuanxu Feature `(emmu-kv +mesh-serving-sync-governor)`.
;;; Pure Gerbil Scheme built directly on native Gerbil Actor and `:std/sync`
;;; (`atomic`, `mutex-guard`), reusing `runtime/emmu-kv/serving-lifecycle-governor.ss`
;;; with zero C/FFI, zero `Any`, and strict `RUNTIME_IMPORTS_SERVER = 0`.
;;;
;;; Unifies synchronization across all twenty-one `server/idwr-mesh/` modules:
;;;   1. Escape-safe one-shot owned locks (`mesh-with-owned-lock`) closing GPU/state
;;;      double-unlocks, continuation-reentry locks, and delimited-escape deadlocks.
;;;   2. Wait-free atomic monotonic sequence counters (`mesh-atomic-seq`).
;;;   3. Atomic CAS one-shot close gates (`mesh-oneshot-gate`) and escape-safe
;;;      refcounted resource caches (`mesh-refcount-cache`) with off-lock load/reclaim.
;;;   4. Wait-free copy-on-write immutable snapshot cells (`mesh-cow-snapshot-cell`).
;;;   5. In-lock strictly monotonic security policy commits (`mesh-monotonic-policy-commit!`).
;;;   6. At-most-once descriptor release (`mesh-daemon-fd-release-once!`), serialized
;;;      single-thread checkpoint scheduler start/stop with off-lock join, and
;;;      escape-safe graceful request drain.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .cc .def)
        (only-in :clan/poo/type Record Bool Symbol Exactly)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/serving-lifecycle-governor
                 serving-singleton-cell
                 serving-singleton-cell?
                 create-serving-singleton-cell
                 serving-cell-peek
                 serving-cell-get-or-init!
                 serving-with-owned-lock)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join!)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update!))

(def *mesh-serving-sync-governor-fault-count* (make-atomic-fxbox 0))
(def (mesh-serving-sync-governor-fault-count) (atomic-fxbox-ref *mesh-serving-sync-governor-fault-count* (memory-order acquire)))
(def (reset-mesh-serving-sync-governor-fault-count!) (atomic-fxbox-set! *mesh-serving-sync-governor-fault-count* 0 (memory-order release)) (void))
(def (%mesh-serving-sync-governor-record-fault-false! _e) (atomic-fxbox-fetch-add! *mesh-serving-sync-governor-fault-count* 1 (memory-order relaxed)) #f)

(export
  ;; Re-exported wait-free singleton cell primitives from Runtime.emmu
  serving-singleton-cell
  serving-singleton-cell?
  create-serving-singleton-cell
  serving-cell-peek
  mesh-program-singleton-get-or-compile!
  ;; 1. Escape-safe one-shot owned lock
  mesh-with-owned-lock
  ;; 2. Wait-free monotonic atomic sequence counter
  mesh-atomic-seq
  mesh-atomic-seq?
  create-mesh-atomic-seq
  mesh-atomic-seq-next!
  mesh-atomic-seq-current
  ;; 3. Atomic CAS one-shot close gate & refcounted resource cache
  mesh-oneshot-gate
  mesh-oneshot-gate?
  create-mesh-oneshot-gate
  mesh-oneshot-gate-try-close!
  mesh-oneshot-gate-closed?
  mesh-refcount-cache
  mesh-refcount-cache?
  create-mesh-refcount-cache
  mesh-refcount-cache-acquire!
  mesh-refcount-cache-release!
  mesh-refcount-cache-stats
  ;; 4. Wait-free copy-on-write immutable snapshot cell
  mesh-cow-snapshot-cell
  mesh-cow-snapshot-cell?
  create-mesh-cow-snapshot-cell
  mesh-cow-snapshot-read
  mesh-cow-snapshot-version
  mesh-cow-snapshot-update!
  ;; 5. In-lock strictly monotonic policy commit
  mesh-monotonic-policy-commit!
  ;; 6. Daemon lifecycle: at-most-once fd release, single-thread scheduler & graceful drain
  mesh-daemon-fd-release-once!
  mesh-daemon-scheduler-try-start!
  mesh-daemon-scheduler-stop-and-join!
  mesh-drain-enter!
  mesh-drain-leave!
  mesh-drain-begin!
  mesh-drain-snapshot
  ;; 7. Sealed POO contract & coordinator
  MeshServingSyncContract
  MeshServingSyncGovernorCoordinator.
  mesh-serving-sync-governor-summary
        mesh-serving-sync-governor-fault-count reset-mesh-serving-sync-governor-fault-count!)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; 1. Escape-Safe One-Shot Owned Lock & Wait-Free Program Singleton Delegation
;; ============================================================================

(def (mesh-with-owned-lock mtx thunk)
  (serving-with-owned-lock mtx thunk))

(defrule (%mesh-lock mtx body ...)
  (mesh-with-owned-lock mtx (lambda () body ...)))

(def (mesh-program-singleton-get-or-compile! (cell : serving-singleton-cell) compile-fn)
  (serving-cell-get-or-init! cell compile-fn))

;; ============================================================================
;; 2. Wait-Free Monotonic Atomic Sequence Counter
;; ============================================================================

(defstruct mesh-atomic-seq
  (name
   counter-box) ;; atomic-fxbox
  final: #t
  transparent: #t
  id: tao3k/kontinuum#mesh-atomic-seq)

(def (create-mesh-atomic-seq (name : :symbol := 'mesh-atomic-seq) (initial : :fixnum := 0))
  (make-mesh-atomic-seq name (make-atomic-fxbox initial)))

(def (mesh-atomic-seq-next! (seq : mesh-atomic-seq)) => :fixnum
  (using (s seq :- mesh-atomic-seq)
    (:- (fx+ (atomic-fxbox-fetch-add! s.counter-box 1 (memory-order acquire-release)) 1)
        :fixnum)))

(def (mesh-atomic-seq-current (seq : mesh-atomic-seq)) => :fixnum
  (using (s seq :- mesh-atomic-seq)
    (:- (atomic-fxbox-ref s.counter-box (memory-order acquire)) :fixnum)))

;; ============================================================================
;; 3. Atomic CAS One-Shot Close Gate & Refcounted Resource Cache
;; ============================================================================

(defstruct mesh-oneshot-gate
  (state-box) ;; atomic-fxbox: 0 = open, 1 = closed
  final: #t
  transparent: #t
  id: tao3k/kontinuum#mesh-oneshot-gate)

(def (create-mesh-oneshot-gate)
  (make-mesh-oneshot-gate (make-atomic-fxbox 0)))

(def (mesh-oneshot-gate-try-close! (gate : mesh-oneshot-gate)) => :boolean
  (using (g gate :- mesh-oneshot-gate)
    (:- (fx= (atomic-fxbox-swap! g.state-box 1 (memory-order acquire-release)) 0) :boolean)))

(def (mesh-oneshot-gate-closed? (gate : mesh-oneshot-gate)) => :boolean
  (using (g gate :- mesh-oneshot-gate)
    (:- (fx= (atomic-fxbox-ref g.state-box (memory-order acquire)) 1) :boolean)))

(defstruct mesh-refcount-cache
  (name
   mu
   entries-ht   ;; key -> (box (cons refcnt value))
   loads-box    ;; atomic-fxbox
   hits-box     ;; atomic-fxbox
   entries-box) ;; atomic-fxbox
  final: #t
  transparent: #t
  id: tao3k/kontinuum#mesh-refcount-cache)

(def (create-mesh-refcount-cache (name : :symbol := 'mesh-refcount-cache))
  (make-mesh-refcount-cache
    name
    (make-completion-fifo-gate (if (symbol? name) name 'fifo-gate))
    (make-hash-table)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

(def (mesh-refcount-cache-acquire! (cache : mesh-refcount-cache) key load-fn
                                   after-load-fn: (after-load-fn #f))
  (using (c cache :- mesh-refcount-cache)
    (let ((hit (with-completion-fifo-gate c.mu
                 (let ((cell (hash-get c.entries-ht key)))
                   (if cell
                     (let ((p (atomic-box-ref cell)))
                       (atomic-box-set! cell (cons (fx+ (car p) 1) (cdr p)))
                       (atomic-fxbox-fetch-add! c.hits-box 1 (memory-order relaxed))
                       (cdr p))
                     #f)))))
      (or hit
          (let ((loaded (load-fn)))
            (when (procedure? after-load-fn)
              (after-load-fn))
            (with-completion-fifo-gate c.mu
              (let ((existing (hash-get c.entries-ht key)))
                (if existing
                  (let ((p (atomic-box-ref existing)))
                    (atomic-box-set! existing (cons (fx+ (car p) 1) (cdr p)))
                    (atomic-fxbox-fetch-add! c.hits-box 1 (memory-order relaxed))
                    (cdr p))
                  (begin
                    (hash-put! c.entries-ht key (make-atomic-box (cons 1 loaded)))
                    (atomic-fxbox-fetch-add! c.loads-box 1 (memory-order relaxed))
                    (atomic-fxbox-set! c.entries-box (hash-length c.entries-ht)
                                       (memory-order release))
                    loaded)))))))))

(def (mesh-refcount-cache-release! (cache : mesh-refcount-cache) key
                                   on-evict-fn: (on-evict-fn #f)) => :boolean
  (using (c cache :- mesh-refcount-cache)
    (let ((evicted?
           (with-completion-fifo-gate c.mu
             (let ((cell (hash-get c.entries-ht key)))
               (if cell
                 (let* ((p (atomic-box-ref cell))
                        (rc (fx- (car p) 1)))
                   (if (fx<= rc 0)
                     (begin
                       (atomic-box-set! cell (cons 0 #f))
                       (hash-remove! c.entries-ht key)
                       (atomic-fxbox-set! c.entries-box (hash-length c.entries-ht)
                                          (memory-order release))
                       #t)
                     (begin
                       (atomic-box-set! cell (cons rc (cdr p)))
                       #f)))
                 #f)))))
      (when (and evicted? (procedure? on-evict-fn))
        (on-evict-fn))
      (:- (if evicted? #t #f) :boolean))))

(def (mesh-refcount-cache-stats (cache : mesh-refcount-cache))
  (using (c cache :- mesh-refcount-cache)
    `((entries . ,(atomic-fxbox-ref c.entries-box (memory-order acquire)))
      (loads   . ,(atomic-fxbox-ref c.loads-box (memory-order acquire)))
      (hits    . ,(atomic-fxbox-ref c.hits-box (memory-order acquire))))))

;; ============================================================================
;; 4. Wait-Free Copy-On-Write Immutable Snapshot Cell
;; ============================================================================

(defstruct mesh-cow-snapshot-cell
  (name
   write-mu
   snap-box    ;; atomic-box holding immutable snapshot value
   version-box) ;; atomic-fxbox
  final: #t
  transparent: #t
  id: tao3k/kontinuum#mesh-cow-snapshot-cell)

(def (create-mesh-cow-snapshot-cell (name : :symbol) initial-snap (initial-ver : :fixnum := 1))
  (make-mesh-cow-snapshot-cell
    name
    (make-completion-fifo-gate (if (symbol? name) name 'fifo-gate))
    (make-atomic-box initial-snap)
    (make-atomic-fxbox initial-ver)))

(def (mesh-cow-snapshot-read (cell : mesh-cow-snapshot-cell))
  (using (c cell :- mesh-cow-snapshot-cell)
    (atomic-box-ref c.snap-box (memory-order acquire))))

(def (mesh-cow-snapshot-version (cell : mesh-cow-snapshot-cell)) => :fixnum
  (using (c cell :- mesh-cow-snapshot-cell)
    (:- (atomic-fxbox-ref c.version-box (memory-order acquire)) :fixnum)))

;; `update-fn` receives `(cur-snap cur-ver)` under `write-mu` and returns
;; `(values commit? next-snap result)`. When `commit?` is true, `next-snap`
;; is release-published BEFORE `version-box` increments so wait-free readers
;; never observe a bumped version paired with a stale snapshot.
(def (mesh-cow-snapshot-update! (cell : mesh-cow-snapshot-cell) update-fn)
  (using (c cell :- mesh-cow-snapshot-cell)
    (with-completion-fifo-gate c.write-mu
      (let ((cur-snap (atomic-box-ref c.snap-box (memory-order acquire)))
            (cur-ver  (atomic-fxbox-ref c.version-box (memory-order acquire))))
        (let-values (((commit? next-snap result) (update-fn cur-snap cur-ver)))
          (when commit?
            (atomic-box-set! c.snap-box next-snap (memory-order release))
            (atomic-fxbox-set! c.version-box (fx+ cur-ver 1) (memory-order release)))
          result)))))

;; ============================================================================
;; 5. In-Lock Strictly Monotonic Security Policy Commit (No Rollback TOCTOU)
;; ============================================================================

(def (mesh-monotonic-policy-commit! mtx version-box candidate-ver on-commit-fn on-reject-fn
                                    auto-advance?: (auto-advance? #f))
  (%mesh-lock mtx
    (let ((cur-ver (atomic-box-ref version-box)))
      (if (or auto-advance? (and (integer? candidate-ver) (> candidate-ver cur-ver)))
        (on-commit-fn cur-ver)
        (on-reject-fn cur-ver)))))

;; ============================================================================
;; 6. Daemon Lifecycle: At-Most-Once FD Release, Single Scheduler & Drain
;; ============================================================================

;; Atomically swaps `fd-box` to `-1` under `mtx` BEFORE invoking `release-fd-fn`
;; outside the lock, ensuring at-most-once descriptor release even if OS unlock
;; throws or escapes.
(def (mesh-daemon-fd-release-once! mtx fd-box release-fd-fn) => :boolean
  (let ((fd-to-close
         (%mesh-lock mtx
           (let ((fd (atomic-box-swap! fd-box -1 'acquire-release)))
             (if (and (integer? fd) (>= fd 0))
               fd
               #f)))))
    (if fd-to-close
      (begin
        (release-fd-fn fd-to-close)
        #t)
      #f)))

;; Serializes periodic checkpoint scheduler startup under `mtx` so concurrent
;; callers cannot double-spawn orphaned background threads.
(def (mesh-daemon-scheduler-try-start! mtx running-box thread-box interval-sec spawn-fn) => :boolean
  (if (not (and (number? interval-sec) (> interval-sec 0)))
    #f
    (let ((claimed?
           (%mesh-lock mtx
             (if (atomic-box-ref running-box)
               #f
               (begin
                 (atomic-box-set! running-box #t)
                 #t)))))
      (if (not claimed?)
        #f
        (let ((ok? #f))
          (:- (unwind-protect
                (let ((th (spawn-fn)))
                  (%mesh-lock mtx
                    (atomic-box-set! thread-box th))
                  (set! ok? #t)
                  #t)
                (unless ok?
                  (%mesh-lock mtx
                    (atomic-box-set! running-box #f)
                    (atomic-box-set! thread-box #f))))
              :boolean))))))

;; Signals stop and detaches thread handle under `mtx`, then joins strictly
;; off-lock so background ticks trying to inspect lifecycle state cannot deadlock.
(def (mesh-daemon-scheduler-stop-and-join! mtx running-box thread-box timeout-sec) => :boolean
  (let ((th (%mesh-lock mtx
              (atomic-box-set! running-box #f 'release)
              (atomic-box-swap! thread-box #f 'acquire-release))))
    (if th
      (begin
        (with-exception-catcher %mesh-serving-sync-governor-record-fault-false!
          (lambda () (host-thread-join! th timeout-sec 'timeout)))
        #t)
      #f)))

(def (mesh-drain-enter! mtx draining-box inflight-box drain-rejects-box) => :boolean
  (:- (%mesh-lock mtx
        (if (atomic-box-ref draining-box)
          (begin
            (atomic-box-update! drain-rejects-box (lambda (cur) (+ cur 1)))
            #f)
          (begin
            (atomic-box-update! inflight-box (lambda (cur) (+ cur 1)))
            #t)))
      :boolean))

(def (mesh-drain-leave! mtx draining-box inflight-box drained-total-box)
  (%mesh-lock mtx
    (atomic-box-update! inflight-box (lambda (cur) (max 0 (- cur 1))))
    (when (atomic-box-ref draining-box)
      (atomic-box-update! drained-total-box (lambda (cur) (+ cur 1))))))

(def (mesh-drain-begin! mtx draining-box inflight-box
                        draining-gate: (draining-gate #f))
  (%mesh-lock mtx
    (atomic-box-set! draining-box #t)
    (when (mesh-oneshot-gate? draining-gate)
      (mesh-oneshot-gate-try-close! draining-gate))
    (atomic-box-ref inflight-box)))

(def (mesh-drain-snapshot mtx draining-box inflight-box drained-total-box drain-rejects-box)
  (%mesh-lock mtx
    (values (atomic-box-ref draining-box)
            (atomic-box-ref inflight-box)
            (atomic-box-ref drained-total-box)
            (atomic-box-ref drain-rejects-box))))

;; ============================================================================
;; 7. Sealed Zero-`Any` POO Contract & Single-Authority Coordinator
;; ============================================================================

(def MeshServingSyncContract
  (.cc (Record
         feature-name:              [(Exactly 'mesh-serving-sync-governor)]
         implementation-name:       [(Exactly 'native-actor-sync-governed-idwr-mesh)]
         complexity-class:          [(Exactly 'O-const-mesh-serving-sync-governance)]
         zero-ffi?:                 [(Exactly #t)]
         zero-ulp-exact?:           [(Exactly #t)]
         authority-module:          [(Exactly 'runtime/emmu-kv/mesh-serving-sync-governor)]
         coordination-substrate:    [(Exactly 'native-gerbil-actor-std-sync)]
         zero-raw-mutex-idwr-mesh:  [Bool]
         zero-raw-mutex-full-repo:  [Bool]
         zero-double-unlock:        [Bool]
         atomic-oneshot-close:      [Bool]
         wait-free-cow-registry:    [Bool]
         monotonic-policy-commit:   [Bool]
         at-most-once-fd-release:   [Bool]
         converged-mesh-modules:    [Integer]
         runtime-imports-server:    [(Exactly 0)])
       identity: 'emmu-kv/mesh-serving-sync-contract
       sealed: #t))

(def (mesh-serving-sync-governor-summary)
  '((authority . runtime/emmu-kv/mesh-serving-sync-governor)
    (feature . mesh-serving-sync-governor)
    (substrate . native-gerbil-actor-std-sync)
    (governed-plane . idwr-mesh)
    (governed-module-count . 21)
    (raw-mutex-count . 0)
    (repo-raw-mutex-count . 0)
    (runtime-imports-server . 0)))

(.def MeshServingSyncGovernorCoordinator.
  feature-name: 'mesh-serving-sync-governor
  implementation-name: 'native-actor-sync-governed-idwr-mesh
  complexity-class: 'O-const-mesh-serving-sync-governance
  zero-ffi?: #t
  zero-ulp-exact?: #t
  authority-module: 'runtime/emmu-kv/mesh-serving-sync-governor
  coordination-substrate: 'native-gerbil-actor-std-sync
  zero-raw-mutex-idwr-mesh: #t
  zero-raw-mutex-full-repo: #t
  zero-double-unlock: #t
  atomic-oneshot-close: #t
  wait-free-cow-registry: #t
  monotonic-policy-commit: #t
  at-most-once-fd-release: #t
  converged-mesh-modules: 21
  runtime-imports-server: 0)
