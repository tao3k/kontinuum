;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority EMMU Serving Lifecycle & HTTP-Plane Synchronization Governor.
;;;
;;; Authoritative runtime module (`Runtime.emmu`) providing pure-Scheme,
;;; zero-FFI synchronization primitives built directly on native Gerbil Actor
;;; and `:std/sync` (`atomic`, `mutex-guard`):
;;;   1. Wait-free acquire/release resettable service cells (`serving-singleton-cell`)
;;;      with release-before-epoch monotonicity, continuation-escape-safe cold-start
;;;      double-check initialization, off-lock replacement disposal, and explicit
;;;      acyclic DAG initialization rank metadata.
;;;   2. Traversal-safe directory path validation (`serving-valid-dir-path?`) and
;;;      fail-closed `lstat` no-follow regular-file unlink (`serving-safe-unlink-regular!`).
;;;   3. direct path closed-guard owned-mutex observer dispatch
;;;      (`serving-guarded-observer-dispatch!`) eliminating closed-state lock traffic
;;;      and post-close mutation races.
;;;   4. Overflow-proof bounded signed decimal token extraction
;;;      (`serving-bounded-signed-decimal`) and atomic critical-section execution
;;;      (`serving-with-owned-lock`).
;;;
;;; Strictly ZERO `Any`, ZERO raw `mutex-lock!`/`mutex-unlock!`, ZERO C/FFI,
;;; ZERO `server/` imports (`RUNTIME_IMPORTS_SERVER = 0`).

(import :gerbil/runtime/thread
        :std/sync/atomic
        :std/sync/completion
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .cc .def)
        (only-in :clan/poo/type Record Bool Symbol Exactly)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-file-info-type host-storage-delete-file host-storage-file-info))

(export
  ;; Constants
  +serving-max-decimal-mag+
  ;; Wait-free acquire/release resettable service cell
  serving-singleton-cell
  serving-singleton-cell?
  serving-singleton-cell-name
  serving-singleton-cell-rank
  create-serving-singleton-cell
  serving-cell-peek
  serving-cell-epoch
  serving-cell-get-or-init!
  serving-cell-swap!
  serving-cell-reset-with!
  serving-cell-clear!
  ;; Path safety & lstat no-follow regular-file unlink
  serving-valid-dir-path?
  serving-safe-unlink-regular!
  ;; direct path closed-guard owned-mutex observer dispatch
  serving-guarded-observer-dispatch!
  ;; Owned-mutex thunk helper & bounded signed decimal extraction
  serving-with-owned-lock
  serving-bounded-signed-decimal
  ;; Single-authority POO contract & coordinator prototype
  EmmuServingLifecycleContract
  ServingLifecycleGovernorCoordinator.
  serving-lifecycle-governor-summary serving-lifecycle-governor-fault-count reset-serving-lifecycle-governor-fault-count!)

(declare (block) (standard-bindings) (extended-bindings))

(def *serving-lifecycle-governor-fault-count* (make-atomic-fxbox 0))
(def (serving-lifecycle-governor-fault-count) => :fixnum (atomic-fxbox-ref *serving-lifecycle-governor-fault-count* (memory-order acquire)))
(def (reset-serving-lifecycle-governor-fault-count!) => :void (atomic-fxbox-set! *serving-lifecycle-governor-fault-count* 0 (memory-order release)) (void))
(def (%serving-lifecycle-governor-record-fault! _e) (atomic-fxbox-fetch-add! *serving-lifecycle-governor-fault-count* 1 (memory-order relaxed)) (void))
(def (%serving-lifecycle-governor-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *serving-lifecycle-governor-fault-count* 1 (memory-order relaxed)) #f)

(def +serving-max-decimal-mag+ 999999999)

;; ============================================================================
;; 1. Wait-Free Acquire/Release Resettable Service Cell
;; ============================================================================

(defstruct serving-singleton-cell
  ((name      : :symbol)
   (rank      : :fixnum)
   (val-box   : :t)       ;; `:std/sync/atomic` atomic-box holding `#f` or valid value
   (epoch-box : :t)       ;; `:std/sync/atomic` atomic-fxbox monotonic publication epoch
   (init-mu   : :t))      ;; native mutex used strictly under `with-completion-fifo-gate`
  final: #t)

(def (create-serving-singleton-cell (name : :symbol) (rank : :fixnum := 0))
  => serving-singleton-cell
  (let ((r (if (fx>= rank 0) rank 0)))
    (make-serving-singleton-cell
      name r (make-atomic-box #f) (make-atomic-fxbox 0) (make-completion-fifo-gate (if (symbol? name) name 'fifo-gate)))))

;; Wait-free O(1) acquire peek of the currently published value (or `#f`).
(def (serving-cell-peek (cell : serving-singleton-cell))
  (atomic-box-ref (serving-singleton-cell-val-box cell) (memory-order acquire)))

;; Wait-free O(1) acquire read of the monotonic publication/reset epoch.
(def (serving-cell-epoch (cell : serving-singleton-cell)) => :fixnum
  (atomic-fxbox-ref (serving-singleton-cell-epoch-box cell) (memory-order acquire)))

(def (%default-present? v) => :boolean
  (if v #t #f))

(def (%invoke-dispose-off-lock! dispose-fn old-val new-val valid?) => :void
  (when (and (procedure? dispose-fn)
             (valid? old-val)
             (not (eq? old-val new-val)))
    (with-catch %serving-lifecycle-governor-record-fault!
      (lambda () (dispose-fn old-val))))
  (void))

;; Wait-free direct path read; escape-safe owned-mutex double-check on cold start.
;; Publishes the new instance with `release` ordering strictly BEFORE advancing
;; the monotonic epoch counter.
(def (serving-cell-get-or-init! (cell : serving-singleton-cell)
                                (make-fn : :procedure)
                                valid?: (valid? %default-present?))
  (let* ((pred (if (procedure? valid?) valid? %default-present?))
         (vbox (serving-singleton-cell-val-box cell))
         (cur  (atomic-box-ref vbox (memory-order acquire))))
    (if (pred cur)
      cur
      (with-completion-fifo-gate (serving-singleton-cell-init-mu cell)
        (let ((again (atomic-box-ref vbox (memory-order acquire))))
          (if (pred again)
            again
            (let ((fresh (make-fn)))
              (unless (pred fresh)
                (error "serving-cell-get-or-init!: factory returned invalid instance"
                       (serving-singleton-cell-name cell) fresh))
              (atomic-box-set! vbox fresh (memory-order release))
              (atomic-fxbox-fetch-add!
                (serving-singleton-cell-epoch-box cell) 1 (memory-order acquire-release))
              fresh)))))))

;; Atomically installs a pre-constructed valid instance under `init-mu` and
;; executes optional `dispose-fn` strictly OFF-LOCK on any distinct previous value.
(def (serving-cell-swap! (cell : serving-singleton-cell)
                         new-val
                         valid?: (valid? %default-present?)
                         dispose-fn: (dispose-fn #f))
  (let ((pred (if (procedure? valid?) valid? %default-present?)))
    (unless (pred new-val)
      (error "serving-cell-swap!: invalid replacement instance"
             (serving-singleton-cell-name cell) new-val))
    (let ((old-val
           (with-completion-fifo-gate (serving-singleton-cell-init-mu cell)
             (let* ((vbox (serving-singleton-cell-val-box cell))
                    (prev (atomic-box-ref vbox (memory-order acquire))))
               (atomic-box-set! vbox new-val (memory-order release))
               (atomic-fxbox-fetch-add!
                 (serving-singleton-cell-epoch-box cell) 1 (memory-order acquire-release))
               prev))))
      (%invoke-dispose-off-lock! dispose-fn old-val new-val pred)
      new-val)))

;; Serialized reset builder for stateful resets that must coordinate cleanup and
;; reconstruction under `init-mu` while still disposing replaced handles off-lock.
(def (serving-cell-reset-with! (cell : serving-singleton-cell)
                               (build-fn : :procedure)
                               valid?: (valid? %default-present?)
                               dispose-fn: (dispose-fn #f))
  (let ((pred (if (procedure? valid?) valid? %default-present?)))
    (let-values (((old-val new-val)
                  (with-completion-fifo-gate (serving-singleton-cell-init-mu cell)
                    (let* ((vbox  (serving-singleton-cell-val-box cell))
                           (prev  (atomic-box-ref vbox (memory-order acquire)))
                           (fresh (build-fn prev)))
                      (unless (pred fresh)
                        (error "serving-cell-reset-with!: builder returned invalid instance"
                               (serving-singleton-cell-name cell) fresh))
                      (atomic-box-set! vbox fresh (memory-order release))
                      (atomic-fxbox-fetch-add!
                        (serving-singleton-cell-epoch-box cell) 1 (memory-order acquire-release))
                      (values prev fresh)))))
      (%invoke-dispose-off-lock! dispose-fn old-val new-val pred)
      new-val)))

;; Atomically clears the cell to `#f` under `init-mu`, advances epoch, and runs
;; optional `dispose-fn` off-lock on any previously published valid value.
(def (serving-cell-clear! (cell : serving-singleton-cell)
                          valid?: (valid? %default-present?)
                          dispose-fn: (dispose-fn #f)) => :void
  (let* ((pred (if (procedure? valid?) valid? %default-present?))
         (old-val
          (with-completion-fifo-gate (serving-singleton-cell-init-mu cell)
            (let* ((vbox (serving-singleton-cell-val-box cell))
                   (prev (atomic-box-ref vbox (memory-order acquire))))
              (atomic-box-set! vbox #f (memory-order release))
              (atomic-fxbox-fetch-add!
                (serving-singleton-cell-epoch-box cell) 1 (memory-order acquire-release))
              prev))))
    (%invoke-dispose-off-lock! dispose-fn old-val #f pred)
    (void)))

;; ============================================================================
;; 2. Traversal-Safe Directory Validation & Symlink-Safe Regular-File Unlink
;; ============================================================================

;; Rejects non-strings, empty paths, embedded NUL bytes, and ` path segments.
(def (serving-valid-dir-path? path) => :boolean
  (if (not (string? path))
    #f
    (let ((n (string-length path)))
      (if (fx= n 0)
        #f
        (:- (let lp ((i 0) (seg-start 0))
              (cond
                ((fx>= i n)
                 (let ((seg-len (fx- n seg-start)))
                   (not (and (fx= seg-len 2)
                             (char=? (string-ref path seg-start) #\.)
                             (char=? (string-ref path (fx+ seg-start 1)) #\.)))))
                (else
                 (let ((c (string-ref path i)))
                   (cond
                     ((fx= (char->integer c) 0) #f)
                     ((or (char=? c #\/) (char=? c #\\))
                      (let ((seg-len (fx- i seg-start)))
                        (if (and (fx= seg-len 2)
                                 (char=? (string-ref path seg-start) #\.)
                                 (char=? (string-ref path (fx+ seg-start 1)) #\.))
                          #f
                          (lp (fx+ i 1) (fx+ i 1)))))
                     (else (lp (fx+ i 1) seg-start)))))))
            :boolean)))))

;; Fail-closed `lstat` no-follow regular-file unlink.
;; Returns `'unlinked`, `'skipped-missing`, or `'rejected-non-regular`; never
;; follows symlinks and never raises on concurrent unlink races.
(def (serving-safe-unlink-regular! (path : :string)) => :symbol
  (let ((info (with-catch %serving-lifecycle-governor-record-fault-false!
                (lambda () (host-storage-file-info path #f)))))
    (cond
      ((not info) 'skipped-missing)
      ((eq? (host-file-info-type info) 'regular)
       (:- (with-catch (lambda (_) (%serving-lifecycle-governor-record-fault! #f) 'skipped-missing)
             (lambda ()
               (host-storage-delete-file path)
               'unlinked))
           :symbol))
      (else 'rejected-non-regular))))

;; ============================================================================
;; 3. direct path Closed-Guard Owned-Mutex Observer Dispatch & Lock Helper
;; ============================================================================

(def (%serving-call-with-fifo-gate (tail-box : AtomicBox) (thunk : :procedure))
  (let* ((my-done (make-completion 'serving-fifo-gate))
         (entered? #f)
         (released? #f)
         (release-now!
          (lambda ()
            (unless released?
              (set! released? #t)
              (unless (eq? (atomic-box-compare-and-swap! tail-box my-done #f (memory-order acquire-release)) my-done)
                (completion-try-post! my-done #t)))))
         (prev (atomic-box-swap! tail-box my-done (memory-order acquire-release))))
    (dynamic-wind
      void
      (lambda ()
        (when (Completion? prev)
          (completion-wait! (:- prev Completion)))
        (set! entered? #t)
        (thunk))
      (lambda ()
        (cond
         (released? (void))
         (entered? (release-now!))
         ((Completion? prev)
          (spawn-actor
            (lambda ()
              (with-catch %serving-lifecycle-governor-record-fault! (lambda () (completion-wait! (:- prev Completion))))
              (release-now!))
            '() 'serving-fifo-gate-handoff #f))
         (else (release-now!)))))))

(def (serving-guarded-observer-dispatch! mu (closed-fn : :procedure) (body-fn : :procedure))
  (unless (closed-fn)
    (let ((run (lambda ()
                 (unless (closed-fn)
                   (body-fn)))))
      (if (atomic-box? mu)
        (%serving-call-with-fifo-gate (:- mu AtomicBox) run)
        (with-completion-fifo-gate mu (run)))))
  (void))

(def (serving-with-owned-lock mu (thunk : :procedure))
  (if (atomic-box? mu)
    (%serving-call-with-fifo-gate (:- mu AtomicBox) thunk)
    (with-completion-fifo-gate mu
      (thunk))))

;; ============================================================================
;; 4. Overflow-Proof Bounded Signed Decimal Token Extraction
;; ============================================================================

(def (%ascii-downcase-char (c : :char)) => :char
  (let ((code (char->integer c)))
    (if (and (fx>= code 65) (fx<= code 90))
      (integer->char (fx+ code 32))
      c)))

(def (%ci-substring-index (hay : :string) (needle : :string))
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (if (or (fx= nlen 0) (fx> nlen hlen))
      #f
      (let lp ((i 0))
        (cond
          ((fx> (fx+ i nlen) hlen) #f)
          ((let eq? ((j 0))
             (cond
               ((fx>= j nlen) #t)
               ((char=? (%ascii-downcase-char (string-ref hay (fx+ i j)))
                        (%ascii-downcase-char (string-ref needle j)))
                (eq? (fx+ j 1)))
               (else #f)))
           i)
          (else (lp (fx+ i 1))))))))

;; Total, overflow-proof signed decimal parser bounded to `[-999999999, +999999999]`.
;; Strips leading zeroes before applying the nine-digit saturation clamp so
;; arbitrary adversarial token outputs never trigger fixnum overflow.
(def (serving-bounded-signed-decimal (s : :string) (key-eq : :string) (fallback : :fixnum := 0))
  => :fixnum
  (let ((idx (%ci-substring-index s key-eq)))
    (if (not idx)
      fallback
      (let* ((n (string-length s))
             (p0 (fx+ idx (string-length key-eq)))
             (neg? (and (fx< p0 n) (char=? (string-ref s p0) #\-)))
             (p1 (if (and (fx< p0 n)
                          (or (char=? (string-ref s p0) #\+)
                              (char=? (string-ref s p0) #\-)))
                   (fx+ p0 1) p0)))
        (:- (let lp ((i p1) (acc 0) (sig-digs 0) (saw-digit? #f) (clamped? #f))
              (if (and (fx< i n)
                       (char>=? (string-ref s i) #\0)
                       (char<=? (string-ref s i) #\9))
                (let ((d (fx- (char->integer (string-ref s i)) 48)))
                  (cond
                    (clamped? (lp (fx+ i 1) +serving-max-decimal-mag+ sig-digs #t #t))
                    ((and (fx= sig-digs 0) (fx= d 0))
                     (lp (fx+ i 1) 0 0 #t #f))
                    ((fx>= sig-digs 9)
                     (lp (fx+ i 1) +serving-max-decimal-mag+ 9 #t #t))
                    (else
                     (lp (fx+ i 1) (fx+ (fx* acc 10) d) (fx+ sig-digs 1) #t #f))))
                (if saw-digit?
                  (if neg? (fx- 0 acc) acc)
                  fallback)))
            :fixnum)))))

;; ============================================================================
;; 5. Single-Authority Governance Contract & POO Coordinator Prototype
;; ============================================================================

(def EmmuServingLifecycleContract
  (.cc (Record feature-name: [(Exactly 'serving-lifecycle-governor)]
               implementation-name: [(Exactly 'native-actor-sync-governed-http-plane)]
               complexity-class: [(Exactly 'O-const-serving-lifecycle-governance)]
               zero-ffi?: [(Exactly #t)]
               zero-ulp-exact?: [(Exactly #t)]
               authority-module: [(Exactly 'runtime/emmu/serving-lifecycle-governor)]
               feature-id: [(Exactly 'serving-lifecycle-governor)]
               coordination-substrate: [(Exactly 'native-gerbil-actor-std-sync)]
               governed-http-module-count: [Integer]
               raw-http-plane-mutex-count: [Integer]
               wait-free-service-cell-enabled?: [Bool]
               off-lock-disposal-enabled?: [Bool]
               atomic-paired-state-enabled?: [Bool]
               lstat-safe-unlink-enabled?: [Bool]
               closed-direct-observer-enabled?: [Bool]
               zero-server-imports-in-runtime?: [Bool]
               summary-tag: [Symbol])
       identity: 'runtime/emmu/serving-lifecycle-contract
       sealed: #t))

(.def ServingLifecycleGovernorCoordinator.
  feature-name: 'serving-lifecycle-governor
  implementation-name: 'native-actor-sync-governed-http-plane
  complexity-class: 'O-const-serving-lifecycle-governance
  zero-ffi?: #t
  zero-ulp-exact?: #t
  authority-module: 'runtime/emmu/serving-lifecycle-governor
  feature-id: 'serving-lifecycle-governor
  coordination-substrate: 'native-gerbil-actor-std-sync
  governed-http-module-count: 12
  raw-http-plane-mutex-count: 0
  wait-free-service-cell-enabled?: #t
  off-lock-disposal-enabled?: #t
  atomic-paired-state-enabled?: #t
  lstat-safe-unlink-enabled?: #t
  closed-direct-observer-enabled?: #t
  zero-server-imports-in-runtime?: #t
  summary-tag: 'http-plane-serving-sync-single-authority)

(def (serving-lifecycle-governor-summary) => :list
  '((authority . runtime/emmu/serving-lifecycle-governor)
    (feature . serving-lifecycle-governor)
    (substrate . native-gerbil-actor-std-sync)
    (governed-plane . http-plane)
    (governed-module-count . 12)
    (raw-mutex-count . 0)))
