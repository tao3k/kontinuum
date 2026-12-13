;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/evolution/features/probationary-distiller/distiller
;;; Feature:   Probationary Upward Distillation Engine, Single Coherent
;;;            Invalidation Fence, Semantic Config Parameter Projection, and
;;;            `ProbationaryDistillerIface` Runtime Adapter.
;;;
;;; Strictly ZERO server imports (`RUNTIME_IMPORTS_SERVER = 0`), ZERO C/FFI
;;; imports, ZERO `Any`, ZERO raw locks.

(import :std/interface
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .def .@ .slot? object?)
        "types.ss")

(export
  probationary-distiller-create
  probationary-distiller-close!
  probationary-distiller-closed?
  probationary-distiller-k-threshold
  probationary-distiller-set-k!
  probationary-distiller-auto-seal-every
  probationary-distiller-set-auto-seal-every!
  probationary-distiller-note-promotion-and-check-seal!
  probationary-distiller-purge-epoch
  probationary-distiller-observe!
  probationary-distiller-purge-cone!
  probationary-distiller-purge-all!
  probationary-distiller-candidate-count
  probationary-distiller-telemetry
  serving-config-proto->semantic-params
  serving-config-proto->bridge-params
  ProbationaryDistillerEngine.
  (struct-out runtime-probationary-distiller-adapter)
  make-probationary-distiller-iface)

(def (probationary-distiller-create (max-entries : :fixnum := +distiller-default-max-entries+)
                                    (k-threshold : :fixnum := +distiller-default-k+)
                                    (auto-seal-every : :fixnum := +distiller-default-auto-seal-every+))
  => probationary-distiller
  (let ((cap (fxmax 8 (fxmin 4096 max-entries)))
        (k   (fxmax 1 (fxmin 16 k-threshold)))
        (as  (fxmax 0 (fxmin 1024 auto-seal-every))))
    (make-probationary-distiller
      (make-completion-fifo-gate 'probationary-distiller)
      (make-atomic-fxbox 0)
      cap
      (make-atomic-fxbox k)
      (make-atomic-fxbox as)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-hash-table)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 1)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0))))

(def (probationary-distiller-closed? (d : probationary-distiller)) => :boolean
  (fx= (atomic-fxbox-ref d.closed-b (memory-order acquire)) 1))

;; Exact-once quiescent shutdown fence: synchronizes under `d.mu`, flips
;; `closed-b` to 1, and clears pending candidates so no post-close promotions fire.
(def (probationary-distiller-close! (d : probationary-distiller)) => :boolean
  (:- (with-completion-fifo-gate d.mu
        (let ((first? (fx= (atomic-fxbox-swap! d.closed-b 1 (memory-order acquire-release)) 0)))
          (when first?
            (atomic-fxbox-fetch-add! d.purge-epoch-box 1 (memory-order release))
            (hash-clear! d.table))
          first?))
      :boolean))

(def (probationary-distiller-purge-epoch (d : probationary-distiller)) => :fixnum
  (atomic-fxbox-ref d.purge-epoch-box (memory-order acquire)))

(def (probationary-distiller-k-threshold (d : probationary-distiller)) => :fixnum
  (atomic-fxbox-ref d.k-box (memory-order acquire)))

(def (probationary-distiller-set-k! (d : probationary-distiller) (new-k : :fixnum)) => :fixnum
  (let ((clamped (fxmax 1 (fxmin 16 new-k))))
    (atomic-fxbox-set! d.k-box clamped (memory-order release))
    clamped))

(def (probationary-distiller-auto-seal-every (d : probationary-distiller)) => :fixnum
  (atomic-fxbox-ref d.auto-seal-every-box (memory-order acquire)))

(def (probationary-distiller-set-auto-seal-every! (d : probationary-distiller)
                                                  (every-n : :fixnum)) => :fixnum
  (let ((clamped (fxmax 0 (fxmin 1024 every-n))))
    (atomic-fxbox-set! d.auto-seal-every-box clamped (memory-order release))
    clamped))

;; Bounded PackStore persistence trigger:
;; Returns `#t` strictly every `auto-seal-every` upward promotions (never seals when 0 or closed).
(def (probationary-distiller-note-promotion-and-check-seal! (d : probationary-distiller)) => :boolean
  (if (probationary-distiller-closed? d)
    #f
    (:- (with-completion-fifo-gate d.mu
          (let ((cadence (atomic-fxbox-ref d.auto-seal-every-box (memory-order acquire))))
            (if (or (probationary-distiller-closed? d) (fx<= cadence 0))
              #f
              (let ((nxt (fx+ (atomic-fxbox-ref d.promotions-since-seal (memory-order acquire)) 1)))
                (if (fx>= nxt cadence)
                  (begin
                    (atomic-fxbox-set! d.promotions-since-seal 0 (memory-order release))
                    (atomic-fxbox-fetch-add! d.auto-seals 1 (memory-order relaxed))
                    #t)
                  (begin
                    (atomic-fxbox-set! d.promotions-since-seal nxt (memory-order release))
                    #f))))))
        :boolean)))

(def (%distiller-key (prompt-hash : :fixnum) (contract-hash : :fixnum) (cone-mask : :fixnum))
  (list prompt-hash contract-hash cone-mask))

(def (%evict-oldest-locked! (tbl : :t)) => :boolean
  (let ((oldest-k #f)
        (oldest-seq #f))
    (hash-for-each
      (lambda (k rec)
        (let ((sq (vector-ref rec 3)))
          (when (or (not oldest-seq) (fx< sq oldest-seq))
            (set! oldest-k k)
            (set! oldest-seq sq))))
      tbl)
    (if oldest-k
      (begin (hash-remove! tbl oldest-k) #t)
      #f)))

;; Record a verified deterministic completion.
;; Optional `expected-purge-epoch` (> 0) closes purge-vs-observe TOCTOU races fail-closed.
;; Returns `(values verdict count)` where `verdict` is one of:
;;   'promote | 'probation | 'drift-reset | 'stale-epoch-rejected | 'already-promoted | 'closed
(def (probationary-distiller-observe! (d : probationary-distiller)
                                      (prompt-hash : :fixnum)
                                      (contract-hash : :fixnum)
                                      (cone-mask : :fixnum)
                                      (answer-text : :string)
                                      (expected-purge-epoch : :fixnum := 0))
  (if (probationary-distiller-closed? d)
    (values 'closed 0)
    (let* ((key (%distiller-key prompt-hash contract-hash cone-mask))
           (seq (fx+ (atomic-fxbox-fetch-add! d.seq-box 1 (memory-order relaxed)) 1))
           (tbl d.table))
      (with-completion-fifo-gate d.mu
        (if (probationary-distiller-closed? d)
          (values 'closed 0)
          (let ((k-req  (atomic-fxbox-ref d.k-box (memory-order acquire)))
                (cur-pe (atomic-fxbox-ref d.purge-epoch-box (memory-order acquire))))
            (atomic-fxbox-fetch-add! d.observations 1 (memory-order relaxed))
            (if (or (fx< expected-purge-epoch 0)
                    (and (fx> expected-purge-epoch 0) (not (fx= expected-purge-epoch cur-pe))))
              (begin
                (atomic-fxbox-fetch-add! d.stale-rejects 1 (memory-order relaxed))
                (values 'stale-epoch-rejected 0))
              (let ((existing (hash-get tbl key)))
                (cond
                  ((not existing)
                   (when (fx>= (hash-length tbl) d.max-entries)
                     (when (%evict-oldest-locked! tbl)
                       (atomic-fxbox-fetch-add! d.evictions 1 (memory-order relaxed))))
                   (if (fx<= k-req 1)
                     (begin
                       (hash-put! tbl key (vector cone-mask answer-text 1 seq #t))
                       (atomic-fxbox-fetch-add! d.promotions 1 (memory-order relaxed))
                       (values 'promote 1))
                     (begin
                       (hash-put! tbl key (vector cone-mask answer-text 1 seq #f))
                       (values 'probation 1))))
                  ((string=? (vector-ref existing 1) answer-text)
                   (if (vector-ref existing 4)
                     (begin
                       (vector-set! existing 3 seq)
                       (values 'already-promoted (vector-ref existing 2)))
                     (let ((nxt (fx+ (vector-ref existing 2) 1)))
                       (if (fx>= nxt k-req)
                         (begin
                           (if (fx<= k-req 1)
                             (begin
                               (vector-set! existing 2 nxt)
                               (vector-set! existing 3 seq)
                               (vector-set! existing 4 #t))
                             (hash-remove! tbl key))
                           (atomic-fxbox-fetch-add! d.promotions 1 (memory-order relaxed))
                           (values 'promote nxt))
                         (begin
                           (vector-set! existing 2 nxt)
                           (vector-set! existing 3 seq)
                           (values 'probation nxt))))))
                  (else
                   (vector-set! existing 1 answer-text)
                   (vector-set! existing 2 1)
                   (vector-set! existing 3 seq)
                   (vector-set! existing 4 #f)
                   (atomic-fxbox-fetch-add! d.drift-resets 1 (memory-order relaxed))
                   (values 'drift-reset 1)))))))))))

;; Single Coherent Invalidation Fence hook: purge every probationary candidate
;; whose fact cone intersects `dirty-cone-mask` OR is unscoped (`cone-mask == 0`),
;; and advance `purge-epoch-box` under `d.mu` to fence in-flight stale completions.
(def (probationary-distiller-purge-cone! (d : probationary-distiller)
                                         (dirty-cone-mask : :fixnum)) => :fixnum
  (if (fx= dirty-cone-mask 0)
    0
    (let* ((tbl d.table)
           (n (:- (with-completion-fifo-gate d.mu
                    (let ((victims '()))
                      (atomic-fxbox-fetch-add! d.purge-epoch-box 1 (memory-order release))
                      (hash-for-each
                        (lambda (k rec)
                          (let ((cm (vector-ref rec 0)))
                            (when (or (fx= cm 0)
                                      (not (fx= (fxand cm dirty-cone-mask) 0)))
                              (set! victims (cons k victims)))))
                        tbl)
                      (for-each (lambda (k) (hash-remove! tbl k)) victims)
                      (length victims)))
                  :fixnum)))
      (when (fx> n 0)
        (atomic-fxbox-fetch-add! d.cone-purges n (memory-order relaxed)))
      n)))

(def (probationary-distiller-purge-all! (d : probationary-distiller)) => :fixnum
  (let* ((tbl d.table)
         (n (:- (with-completion-fifo-gate d.mu
                  (atomic-fxbox-fetch-add! d.purge-epoch-box 1 (memory-order release))
                  (let ((cnt (hash-length tbl)))
                    (when (fx> cnt 0) (hash-clear! tbl))
                    cnt))
                :fixnum)))
    (when (fx> n 0)
      (atomic-fxbox-fetch-add! d.cone-purges n (memory-order relaxed)))
    n))

(def (probationary-distiller-candidate-count (d : probationary-distiller)) => :fixnum
  (:- (with-completion-fifo-gate d.mu
        (hash-length d.table))
      :fixnum))

(def (probationary-distiller-telemetry (d : probationary-distiller)) => :list
  `((k-threshold           . ,(probationary-distiller-k-threshold d))
    (auto-seal-every       . ,(probationary-distiller-auto-seal-every d))
    (promotions-since-seal . ,(atomic-fxbox-ref d.promotions-since-seal (memory-order acquire)))
    (auto-seals            . ,(atomic-fxbox-ref d.auto-seals (memory-order acquire)))
    (candidates            . ,(probationary-distiller-candidate-count d))
    (observations          . ,(atomic-fxbox-ref d.observations (memory-order acquire)))
    (promotions            . ,(atomic-fxbox-ref d.promotions (memory-order acquire)))
    (drift-resets          . ,(atomic-fxbox-ref d.drift-resets (memory-order acquire)))
    (cone-purges           . ,(atomic-fxbox-ref d.cone-purges (memory-order acquire)))
    (evictions             . ,(atomic-fxbox-ref d.evictions (memory-order acquire)))
    (purge-epoch           . ,(atomic-fxbox-ref d.purge-epoch-box (memory-order acquire)))
    (stale-rejects         . ,(atomic-fxbox-ref d.stale-rejects (memory-order acquire)))))

;; Extract semantic serving policy knobs (`enable-thinking?`, `proj-mode-code`,
;; `gdn-snapshot-slots`) from `ServingConfigDomain.` for TurnConfigFence & LeaseSlab sync.
(def (serving-config-proto->semantic-params proto)
  (if (not (object? proto))
    (values #t 1 8)
    (let* ((eth   (if (.slot? proto 'enable-thinking) (not (not (.@ proto enable-thinking))) #t))
           (fmode (if (.slot? proto 'fact-projection-mode) (.@ proto fact-projection-mode) 'dfa-constrained))
           (gdn   (if (.slot? proto 'gdn-snapshot-slots) (.@ proto gdn-snapshot-slots) 8))
           (pcode (cond ((eq? fmode 'disabled) 0)
                        ((eq? fmode 'decision-head) 2)
                        ((eq? fmode 'tool-boundary) 3)
                        (else 1)))
           (cl-g  (fxmax 1 (fxmin 32 (if (fixnum? gdn) gdn 8)))))
      (values eth pcode cl-g))))

;; Live bridge parameter projection from a `ServingConfigDomain.` prototype:
;; (values thermal-mw enabled? slice-us k-threshold fact-projection-mode).
;; The host share percentage scales the thermal envelope linearly.
(def (serving-config-proto->bridge-params proto)
  (if (not (object? proto))
    (values 28000 #t 1200 +distiller-default-k+ 'dfa-constrained)
    (let* ((share  (if (.slot? proto 'host-share-pct) (.@ proto host-share-pct) 100))
           (sl-us  (if (.slot? proto 'slice-us) (.@ proto slice-us) 1200))
           (fmode  (if (.slot? proto 'fact-projection-mode) (.@ proto fact-projection-mode) 'dfa-constrained))
           (k-raw  (if (.slot? proto 'k-max) (.@ proto k-max) +distiller-default-k+))
           (cl-sh  (fxmax 10 (fxmin 100 (if (fixnum? share) share 100))))
           (mw     (fx+ 6000 (fx* cl-sh 220)))
           (en?    (not (eq? fmode 'disabled)))
           (cl-sl  (fxmax 100 (fxmin 1500 (if (fixnum? sl-us) sl-us 1200))))
           (cl-k   (fxmax 1 (fxmin 16 (if (fixnum? k-raw) k-raw +distiller-default-k+)))))
      (values mw en? cl-sl cl-k fmode))))

(.def (ProbationaryDistillerEngine. self)
  feature-name:        'probationary-upward-distiller
  implementation-name: 'bounded-consensus-upward-distiller-and-invalidation-fence
  zero-ffi?:           #t
  zero-ulp-exact?:     #t
  create:              probationary-distiller-create
  observe!:            probationary-distiller-observe!
  purge-cone!:         probationary-distiller-purge-cone!
  telemetry:           probationary-distiller-telemetry)

(defstruct runtime-probationary-distiller-adapter
  ((distiller : probationary-distiller))
  final: #t)

(implement ProbationaryDistillerIface runtime-probationary-distiller-adapter
  (closed?
    (lambda (self)
      (probationary-distiller-closed? (runtime-probationary-distiller-adapter-distiller self))))
  (k-threshold
    (lambda (self)
      (probationary-distiller-k-threshold (runtime-probationary-distiller-adapter-distiller self))))
  (purge-epoch
    (lambda (self)
      (probationary-distiller-purge-epoch (runtime-probationary-distiller-adapter-distiller self))))
  (candidate-count
    (lambda (self)
      (probationary-distiller-candidate-count (runtime-probationary-distiller-adapter-distiller self))))
  (observe!
    (lambda (self prompt-hash contract-hash cone-mask answer-text expected-purge-epoch)
      (let-values (((verdict cnt)
                    (probationary-distiller-observe!
                      (runtime-probationary-distiller-adapter-distiller self)
                      prompt-hash contract-hash cone-mask answer-text expected-purge-epoch)))
        (vector verdict cnt))))
  (purge-cone!
    (lambda (self dirty-cone-mask)
      (probationary-distiller-purge-cone!
        (runtime-probationary-distiller-adapter-distiller self) dirty-cone-mask)))
  (telemetry
    (lambda (self)
      (probationary-distiller-telemetry (runtime-probationary-distiller-adapter-distiller self)))))

(def (make-probationary-distiller-iface (d : probationary-distiller))
  (ProbationaryDistillerIface (make-runtime-probationary-distiller-adapter d)))
