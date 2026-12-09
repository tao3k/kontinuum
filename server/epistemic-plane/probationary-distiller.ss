;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Probationary L2 -> L0 Upward Distillation Engine & `Runtime.config` Sync
;;; (`server/epistemic-plane/probationary-distiller.ss`, ADR-0196 Wave-13).
;;;
;;; Closes two Horizon 2 Post-Bandwidth Epistemic Convergence feedback loops
;;; with strictly ZERO C/FFI imports:
;;;   1. **Live L2 -> L0 Automatic Upward Distillation (`k >= 3`)**:
;;;      Observes repeated deterministic `SpecComplete` L2 completions keyed by
;;;      `(prompt-hash, contract-hash, cone-mask)`. Only when `k` consecutive
;;;      observations agree byte-for-byte on the verified `answer-text` does it
;;;      emit a `'promote` signal to install & graduate the morphism into the
;;;      live L0 `still` slab. Non-deterministic drift resets the counter;
;;;      external fact mutations purge every intersecting candidate atomically
;;;      under the Single Coherent Invalidation Fence (Defect M9).
;;;   2. **Live `Runtime.config` POO Hot-Reload Bridge (Zero-Restart)**:
;;;      Translates active `ServingConfigDomain.` POO prototypes (and rollbacks)
;;;      into live `PostBandwidthLiveBridge` control knobs (`thermal-cap-mw`,
;;;      `short-circuit-enabled?`, `slice-us`, `k-threshold`) with O(1) gen checks.

(import :std/sync/atomic
        (only-in :std/sync/mutex-guard with-owned-mutex-wait)
        (only-in :clan/poo/object .@ .slot? object?))

(export
  (struct-out probationary-distiller)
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
  serving-config-proto->bridge-params
  serving-config-proto->semantic-params)

(def +distiller-default-max-entries+ 256)
(def +distiller-default-k+ 3)
(def +distiller-default-auto-seal-every+ 8)

;; Candidate record: #(cone-mask answer-text count seq promoted?)
(defstruct probationary-distiller
  ((mu                    : :mutex)
   (closed-b              : :t) ;; atomic-fxbox: 0=open, 1=closed (RT-43c)
   (max-entries           : :fixnum)
   (k-box                 : :t) ;; atomic-fxbox in [1, 16]
   (auto-seal-every-box   : :t) ;; atomic-fxbox in [0, 1024] (0 = disabled)
   (promotions-since-seal : :t) ;; atomic-fxbox
   (auto-seals            : :t) ;; atomic-fxbox
   (table                 : :t) ;; bounded hash: composite-key -> #(cone answer count seq promoted?)
   (seq-box               : :t) ;; monotonic sequence for bounded oldest-eviction
   (purge-epoch-box       : :t) ;; monotonic invalidation epoch fenced across purge vs observe!
   (observations          : :t)
   (promotions            : :t)
   (drift-resets          : :t)
   (cone-purges           : :t)
   (evictions             : :t)
   (stale-rejects         : :t))
  final: #t)

(def (probationary-distiller-create (max-entries : :fixnum := +distiller-default-max-entries+)
                                    (k-threshold : :fixnum := +distiller-default-k+)
                                    (auto-seal-every : :fixnum := +distiller-default-auto-seal-every+))
  => probationary-distiller
  (let ((cap (fxmax 8 (fxmin 4096 max-entries)))
        (k   (fxmax 1 (fxmin 16 k-threshold)))
        (as  (fxmax 0 (fxmin 1024 auto-seal-every))))
    (make-probationary-distiller
      (make-mutex 'probationary-distiller)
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

;; Exact-once quiescent shutdown fence (RT-43c): synchronizes under `d.mu`,
;; flips `closed-b` to 1, and clears pending candidates so no post-close promotions fire.
(def (probationary-distiller-close! (d : probationary-distiller)) => :boolean
  (:- (with-owned-mutex-wait d.mu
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

;; Bounded PackStore persistence trigger (ADR-0200 Wave-14, RT-43c):
;; Returns `#t` strictly every `auto-seal-every` upward promotions (never seals when 0 or closed).
(def (probationary-distiller-note-promotion-and-check-seal! (d : probationary-distiller)) => :boolean
  (if (probationary-distiller-closed? d)
    #f
    (:- (with-owned-mutex-wait d.mu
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

;; Record a verified deterministic L2 completion.
;; Optional `expected-purge-epoch` (> 0) closes purge-vs-observe TOCTOU races fail-closed!
;; Returns `(values verdict count)` where `verdict` is one of:
;;   - `'promote`             : reached `k` consecutive identical completions; caller installs into L0
;;   - `'probation`           : accumulated clean consecutive match (`1 <= count < k`)
;;   - `'drift-reset`         : answer differed from prior observation; reset to `count = 1`
;;   - `'stale-epoch-rejected`: concurrent purge advanced epoch before observation locked
;;   - `'already-promoted`    : k=1 witness already promoted with identical answer (RT-43a)
;;   - `'closed`              : distiller closed via exact-once shutdown fence (RT-43c)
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
      (with-owned-mutex-wait d.mu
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
                       ;; Record promoted witness even at k=1 so a contradicting answer triggers drift-reset!
                       (hash-put! tbl key (vector cone-mask answer-text 1 seq #t))
                       (atomic-fxbox-fetch-add! d.promotions 1 (memory-order relaxed))
                       (values 'promote 1))
                     (begin
                       (hash-put! tbl key (vector cone-mask answer-text 1 seq #f))
                       (values 'probation 1))))
                  ((string=? (vector-ref existing 1) answer-text)
                   ;; RT-43a: Never re-promote an already-promoted k=1 witness!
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
                   ;; Non-deterministic drift: reset probation counter to 1 with newest sample.
                   (vector-set! existing 1 answer-text)
                   (vector-set! existing 2 1)
                   (vector-set! existing 3 seq)
                   (vector-set! existing 4 #f)
                   (atomic-fxbox-fetch-add! d.drift-resets 1 (memory-order relaxed))
                   (values 'drift-reset 1)))))))))))

;; Single Coherent Invalidation Fence hook (RT-43b): purge every probationary candidate
;; whose fact cone intersects `dirty-cone-mask` OR is unscoped (`cone-mask == 0`),
;; and advance `purge-epoch-box` under `d.mu` to fence in-flight stale L2 completions.
(def (probationary-distiller-purge-cone! (d : probationary-distiller)
                                         (dirty-cone-mask : :fixnum)) => :fixnum
  (if (fx= dirty-cone-mask 0)
    0
    (let* ((tbl d.table)
           (n (:- (with-owned-mutex-wait d.mu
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
         (n (:- (with-owned-mutex-wait d.mu
                  (atomic-fxbox-fetch-add! d.purge-epoch-box 1 (memory-order release))
                  (let ((cnt (hash-length tbl)))
                    (when (fx> cnt 0) (hash-clear! tbl))
                    cnt))
                :fixnum)))
    (when (fx> n 0)
      (atomic-fxbox-fetch-add! d.cone-purges n (memory-order relaxed)))
    n))

(def (probationary-distiller-candidate-count (d : probationary-distiller)) => :fixnum
  (:- (with-owned-mutex-wait d.mu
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

;; Pure declarative translation from a `Profiles.Config` `ServingConfigDomain.` POO
;; prototype into live `PostBandwidthLiveBridge` control parameters (`0` FFI):
;;   - `bandwidth-cap-pct` in `[10, 100]` -> `thermal-cap-mw` in `[8200, 28000]` mW
;;   - `fact-projection-mode == 'disabled` -> disables L0 short-circuit live (`#f`)
;;   - `slice-us` in `[100, 1500]` -> live VSync frame slice target
;;   - `k-max` in `[1, 64]` -> clamped probation threshold hint in `[1, 16]`
(def (serving-config-proto->bridge-params proto)
  (if (not (object? proto))
    (values 28000 #t 1200 +distiller-default-k+ 'dfa-constrained)
    (let* ((bw-pct (if (.slot? proto 'bandwidth-cap-pct) (.@ proto bandwidth-cap-pct) 100))
           (sl-us  (if (.slot? proto 'slice-us) (.@ proto slice-us) 1200))
           (fmode  (if (.slot? proto 'fact-projection-mode) (.@ proto fact-projection-mode) 'dfa-constrained))
           (k-raw  (if (.slot? proto 'k-max) (.@ proto k-max) +distiller-default-k+))
           (cl-bw  (fxmax 10 (fxmin 100 (if (fixnum? bw-pct) bw-pct 100))))
           (mw     (fx+ 6000 (fx* cl-bw 220)))
           (en?    (not (eq? fmode 'disabled)))
           (cl-sl  (fxmax 100 (fxmin 1500 (if (fixnum? sl-us) sl-us 1200))))
           (cl-k   (fxmax 1 (fxmin 16 (if (fixnum? k-raw) k-raw +distiller-default-k+)))))
      (values mw en? cl-sl cl-k fmode))))

;; M29a: Extract semantic serving policy knobs (`enable-thinking?`, `proj-mode-code`,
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
