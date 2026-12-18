;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority Serving Control Synchronization Governor
;;; (`runtime/continuation/control-sync-governor.ss`, mounted via Yuanxu Feature
;;; `(continuation +control-sync-governor)`).
;;;
;;; Provides reusable, strictly zero-raw-mutex native `:std/sync` coordination
;;; primitives for the continuation, epistemic, delimited-control, and scheduler
;;; serving planes (`RUNTIME_IMPORTS_SERVER = 0`, ZERO C/FFI, ZERO `Any`):
;;;   1. Lock-free CAS atomic helpers (`atomic-fxbox-max!`, `atomic-fxbox-ior!`,
;;;      `atomic-fxbox-next-seq!`).
;;;   2. Acquire/release lazy-once Ascent oracle cache with owned-mutex
;;;      serialized session opening and parallel off-lock execution.
;;;   3. Wait-free acquire/release copy-on-write bounded cache snapshots with
;;;      exact native resource ownership transfer and duplicate destruction.
;;;   4. Lstat no-follow regular-file bounded S-expression loading and wait-free
;;;      atomic temp+rename S-expression persistence.

(import :std/error
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .def .cc force-object object?)
        (only-in :clan/poo/type Record Bool Exactly String Symbol element?)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-file-info-size host-file-info-type host-storage-call-with-input-file host-storage-call-with-output-file host-storage-delete-file host-storage-file-exists? host-storage-file-info host-storage-rename-file)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-current-pid))

(export
  +control-sync-max-sexp-bytes+
  +control-sync-max-u32+
  atomic-fxbox-max!
  atomic-fxbox-ior!
  atomic-fxbox-next-seq!
  (struct-out oracle-session-cache)
  create-oracle-session-cache
  oracle-cache-compiled?
  oracle-cache-get-program
  oracle-cache-open-session!
  (struct-out cow-bounded-cache)
  create-cow-bounded-cache
  cow-cache-ref
  cow-cache-length
  cow-cache-max-cap
  cow-cache-get-or-insert!
  valid-exact-u32?
  control-sync-cow-cache-admissible?
  read-bounded-regular-sexp
  write-atomic-sexp!
  ContinuationControlSyncContract
  ControlSyncGovernorCoordinator.
  control-sync-governor-sealed?
  control-sync-governor-summary control-sync-governor-fault-count reset-control-sync-governor-fault-count!)

(declare (block) (standard-bindings) (extended-bindings))

(def *control-sync-governor-fault-count* (make-atomic-fxbox 0))
(def (control-sync-governor-fault-count) => :fixnum (atomic-fxbox-ref *control-sync-governor-fault-count* (memory-order acquire)))
(def (reset-control-sync-governor-fault-count!) => :void (atomic-fxbox-set! *control-sync-governor-fault-count* 0 (memory-order release)) (void))
(def (%control-sync-governor-record-fault! _e) (atomic-fxbox-fetch-add! *control-sync-governor-fault-count* 1 (memory-order relaxed)) (void))
(def (%control-sync-governor-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *control-sync-governor-fault-count* 1 (memory-order relaxed)) #f)

(def +control-sync-max-sexp-bytes+ 65536)
(def +control-sync-max-u32+ #xFFFFFFFF)

;; ============================================================================
;; 1. Lock-Free CAS Atomic Helpers (Monotonic Max, Lossless Bitmask, Sequence)
;; ============================================================================

;; Atomically advance `fxbox` to `max(cur, incoming)` via acquire-release CAS.
;; Prevents lagging concurrent invalidators from regressing monotonic epochs.
(def (atomic-fxbox-max! fxbox (incoming : :fixnum)) => :fixnum
  (let lp ()
    (let ((cur (:- (atomic-fxbox-ref fxbox (memory-order acquire)) :fixnum)))
      (if (fx<= incoming cur)
        cur
        (if (fx= (atomic-fxbox-compare-and-swap! fxbox cur incoming (memory-order acquire-release))
                 cur)
          incoming
          (lp))))))

;; Atomically union `mask` into `fxbox` via acquire-release CAS.
;; Eliminates lost concurrent invalidation cone bits under parallel invalidation.
(def (atomic-fxbox-ior! fxbox (mask : :fixnum)) => :fixnum
  (if (fx= mask 0)
    (:- (atomic-fxbox-ref fxbox (memory-order acquire)) :fixnum)
    (let lp ()
      (let* ((cur  (:- (atomic-fxbox-ref fxbox (memory-order acquire)) :fixnum))
             (next (fxior cur mask)))
        (if (fx= next cur)
          cur
          (if (fx= (atomic-fxbox-compare-and-swap! fxbox cur next (memory-order acquire-release))
                   cur)
            next
            (lp)))))))

;; Wait-free strictly monotonic positive sequence generator (`1, 2, 3, ...`).
(def (atomic-fxbox-next-seq! fxbox) => :fixnum
  (fx+ (:- (atomic-fxbox-fetch-add! fxbox 1 (memory-order relaxed)) :fixnum) 1))

;; ============================================================================
;; 2. Acquire/Release Lazy-Once Oracle Cache & Serialized Session Opener
;; ============================================================================

(defstruct oracle-session-cache
  ((name       : :symbol)
   (mu         : :t)
   (prog-box   : :t)
   (builder-fn : :procedure))
  final: #t
  id: tao3k/kontinuum#oracle-session-cache)

(def (create-oracle-session-cache (name : :symbol) (builder-fn : :procedure))
  => oracle-session-cache
  (make-oracle-session-cache name (make-completion-fifo-gate (if (symbol? name) name 'fifo-gate)) (make-atomic-box #f) builder-fn))

(def (oracle-cache-compiled? (cache : oracle-session-cache)) => :boolean
  (if (atomic-box-ref (oracle-session-cache-prog-box cache) (memory-order acquire))
    #t #f))

(def (oracle-cache-get-program (cache : oracle-session-cache))
  (using (c cache :- oracle-session-cache)
    (or (atomic-box-ref c.prog-box (memory-order acquire))
        (with-completion-fifo-gate c.mu
          (or (atomic-box-ref c.prog-box (memory-order acquire))
              (let ((built (c.builder-fn)))
                (atomic-box-set! c.prog-box built (memory-order release))
                built))))))

;; Serializes lazy compilation and session opening under owned-mutex guard so
;; shared prototype slot tables never race concurrently, while allowing callers
;; to execute transactions and fixpoint runs in full parallel off-lock.
(def (oracle-cache-open-session! (cache : oracle-session-cache) (open-session-fn : :procedure))
  (using (c cache :- oracle-session-cache)
    (with-completion-fifo-gate c.mu
      (let ((prog (or (atomic-box-ref c.prog-box (memory-order acquire))
                      (let ((built (c.builder-fn)))
                        (atomic-box-set! c.prog-box built (memory-order release))
                        built))))
        (open-session-fn prog)))))

;; ============================================================================
;; 3. Wait-Free Acquire/Release Copy-on-Write Bounded Cache
;; ============================================================================

(defstruct cow-bounded-cache
  ((name     : :symbol)
   (mu       : :t)
   (snap-box : :t)
   (max-cap  : :fixnum))
  final: #t
  id: tao3k/kontinuum#cow-bounded-cache)

(def (create-cow-bounded-cache (name : :symbol) (max-cap : :fixnum)) => cow-bounded-cache
  (let ((cap (fxmax 0 max-cap)))
    (make-cow-bounded-cache name (make-completion-fifo-gate (if (symbol? name) name 'fifo-gate)) (make-atomic-box (make-hash-table)) cap)))

(def (cow-cache-ref (cache : cow-bounded-cache) key)
  (let ((snap (atomic-box-ref (cow-bounded-cache-snap-box cache) (memory-order acquire))))
    (hash-get snap key)))

(def (cow-cache-length (cache : cow-bounded-cache)) => :fixnum
  (let ((snap (atomic-box-ref (cow-bounded-cache-snap-box cache) (memory-order acquire))))
    (hash-length snap)))

(def (cow-cache-max-cap (cache : cow-bounded-cache)) => :fixnum
  (cow-bounded-cache-max-cap cache))

(def (%clone-hash-with-entry src key val)
  (let ((dst (hash-copy src)))
    (hash-put! dst key val)
    dst))

;; Wait-free acquire lookup on hit; off-lock construction on miss; owned-mutex
;; copy-on-write snapshot publication with exact duplicate cleanup and overflow
;; ownership transfer. Returns `(values value owned? hit?)`.
(def (cow-cache-get-or-insert! (cache : cow-bounded-cache) key
                               (build-fn : :procedure)
                               (destroy-fn : :procedure))
  (using (c cache :- cow-bounded-cache)
    (let* ((snap0 (atomic-box-ref c.snap-box (memory-order acquire)))
           (hit0  (hash-get snap0 key)))
      (if hit0
        (values hit0 #f #t)
        (let ((built (build-fn))
              (committed? #f)
              (dup-existing #f)
              (overflow? #f))
          (try
            (with-completion-fifo-gate c.mu
              (let* ((cur   (atomic-box-ref c.snap-box (memory-order acquire)))
                     (again (hash-get cur key)))
                (cond
                 (again
                  (set! dup-existing again)
                  (set! committed? #t))
                 ((fx< (hash-length cur) c.max-cap)
                  (let ((next (%clone-hash-with-entry cur key built)))
                    (atomic-box-set! c.snap-box next (memory-order release))
                    (set! committed? #t)))
                 (else
                  (set! overflow? #t)
                  (set! committed? #t)))))
            (finally
              (unless committed?
                (with-catch %control-sync-governor-record-fault! (lambda () (destroy-fn built))))))
          (cond
           (dup-existing
            (destroy-fn built)
            (values dup-existing #f #t))
           (overflow?
            (values built #t #f))
           (else
            (values built #f #f))))))))

;; ============================================================================
;; 4. Lstat No-Follow Bounded S-Expression Loader & Wait-Free Atomic Writer
;; ============================================================================

(def (valid-exact-u32? v) => :boolean
  (if (and (integer? v) (exact? v) (>= v 0) (<= v +control-sync-max-u32+))
    #t #f))

(def (control-sync-cow-cache-admissible?
       (len : :fixnum)
       (max-cap : :fixnum)
       (epoch-prev : :fixnum)
       (epoch-next : :fixnum)) => :boolean
  (if (and (fixnum? len) (fixnum? max-cap) (fixnum? epoch-prev) (fixnum? epoch-next)
           (fx>= max-cap 0) (fx>= len 0) (fx<= len max-cap)
           (fx>= epoch-prev 0) (fx>= epoch-next epoch-prev))
    #t #f))

;; Fail-closed regular-file S-expression loader:
;; - Uses `file-info path #f` (`lstat`, never follows symlinks)
;; - Requires file type `'regular`
;; - Enforces `size <= max-bytes` BEFORE opening/reading to block OOM DoS
(def (read-bounded-regular-sexp path (max-bytes : :fixnum := +control-sync-max-sexp-bytes+))
  (with-catch
    %control-sync-governor-record-fault-false!
    (lambda ()
      (and (string? path)
           (fx> (string-length path) 0)
           (fx> max-bytes 0)
           (let ((fi (host-storage-file-info path #f)))
             (and (eq? (host-file-info-type fi) 'regular)
                  (<= (host-file-info-size fi) max-bytes)
                  (host-storage-call-with-input-file path read)))))))

;; Wait-free PID+atomic-seq temporary file writer with atomic rename and
;; unwind-safe temporary unlink on failure.
(def (write-atomic-sexp! (path : :string) (tag : :string) seq-box form) => :void
  (unless (and (string? path) (fx> (string-length path) 0)
               (string? tag) (fx> (string-length tag) 0))
    (error "write-atomic-sexp!: path and tag must be non-empty strings" path tag))
  (let* ((seq (atomic-fxbox-next-seq! seq-box))
         (tmp (string-append path "." tag "." (number->string (host-process-current-pid)) "."
                             (number->string seq) ".tmp"))
         (renamed? #f))
    (try
      (host-storage-call-with-output-file (list path: tmp create: 'maybe truncate: #t)
        (lambda (port)
          (write form port)
          (newline port)
          (force-output port)))
      (host-storage-rename-file tmp path)
      (set! renamed? #t)
      (finally
        (unless renamed?
          (with-catch %control-sync-governor-record-fault!
            (lambda () (when (host-storage-file-exists? tmp) (host-storage-delete-file tmp)))))))
    (void)))

;; ============================================================================
;; 5. Single-Authority Governance Contract & POO Coordinator Prototype
;; ============================================================================

(def ContinuationControlSyncContract
  (.cc (Record feature-name: [(Exactly 'control-sync-governor)]
               implementation-name: [(Exactly 'native-actor-sync-governed-serving-control-plane)]
               complexity-class: [(Exactly 'O-const-serving-control-sync-governance)]
               zero-ffi?: [(Exactly #t)]
               zero-ulp-exact?: [(Exactly #t)]
               authority-module: [(Exactly 'runtime/continuation/control-sync-governor)]
               feature-id: [(Exactly 'control-sync-governor)]
               coordination-substrate: [(Exactly 'native-gerbil-actor-std-sync)]
               governed-plane-count: [Integer]
               raw-control-plane-mutex-count: [Integer]
               wait-free-cow-cache-enabled?: [Bool]
               monotonic-epoch-max-enabled?: [Bool]
               lossless-cone-ior-enabled?: [Bool]
               lstat-bounded-sexp-io-enabled?: [Bool]
               oracle-session-serialized?: [Bool]
               zero-server-imports-in-runtime?: [Bool]
               summary-tag: [Symbol])
       identity: 'runtime/continuation/control-sync-contract
       sealed: #t))

(.def ControlSyncGovernorCoordinator.
  feature-name: 'control-sync-governor
  implementation-name: 'native-actor-sync-governed-serving-control-plane
  complexity-class: 'O-const-serving-control-sync-governance
  zero-ffi?: #t
  zero-ulp-exact?: #t
  authority-module: 'runtime/continuation/control-sync-governor
  feature-id: 'control-sync-governor
  coordination-substrate: 'native-gerbil-actor-std-sync
  governed-plane-count: 4
  raw-control-plane-mutex-count: 0
  wait-free-cow-cache-enabled?: #t
  monotonic-epoch-max-enabled?: #t
  lossless-cone-ior-enabled?: #t
  lstat-bounded-sexp-io-enabled?: #t
  oracle-session-serialized?: #t
  zero-server-imports-in-runtime?: #t
  summary-tag: 'serving-control-sync-single-authority)

(def (control-sync-governor-summary) => :list
  '((authority . runtime/continuation/control-sync-governor)
    (feature . control-sync-governor)
    (substrate . native-gerbil-actor-std-sync)
    (governed-planes . (continuation-plane epistemic-plane delimited-control scheduler-plane))
    (raw-mutex-count . 0)))

(def *control-sync-governor-sealed*
  (begin
    (force-object ContinuationControlSyncContract)
    (force-object ControlSyncGovernorCoordinator.)
    (if (and (object? ControlSyncGovernorCoordinator.)
             (element? ContinuationControlSyncContract ControlSyncGovernorCoordinator.))
      #t #f)))

(def (control-sync-governor-sealed?) => :boolean
  *control-sync-governor-sealed*)
