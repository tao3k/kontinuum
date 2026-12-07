;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-3 Resident Bounded C11 ADR-0113 ARM64 I8MM Q6_K Head-Handle Bank &
;;; Multi-Wave Stage-4 Wavefront Scorer (`ADR-0127`, `REQ-BANK-1,2,5`).
;;;
;;; Key guarantees:
;;;   - Strict u32 tenant isolation (`[1, 4294967295]`, HTTP `403`, zero fallback).
;;;   - Exclusive single-owner lease per resident C11 handle (`'idle <-> 'active`)
;;;     preventing concurrent data races on mutable C11 scratch buffers
;;;     (`tail_buf`, `q8_acts`, `q8_pairs`, `sparse_out`, `ref_ids`, `ref_scores`).
;;;   - `'opening` slot reservation keeps mutex hold times sub-microsecond:
;;;     `open-fn` (`c-kont-e2e-head-open`) and `close-fn` (`c-kont-e2e-head-close`)
;;;     ALWAYS execute outside `bank.mu`, while `opened == active + idle + closed`
;;;     and `active + opening + idle <= max_slots` hold at every quiescent instant.
;;;   - Double-release-proof leases (`released?` box + monotonic slot `gen`).
;;;   - Graceful drain closes all idle slots immediately and closes active handles
;;;     on release, guaranteeing `opened == closed` (`leaked_handles == 0`).

(import :tao3k/kontinuum/csrc/ffi-unified-e2e-wave
        :tao3k/kontinuum/runtime/residency/microkernel-serving-governor
        :tao3k/kontinuum/runtime/residency/subspace-head-bank-policy
        :tao3k/kontinuum/runtime/residency/head-bank-budget-policy)

(export (struct-out i8mm-head-slot)
        (struct-out i8mm-head-lease)
        (struct-out i8mm-head-bank)
        new-i8mm-head-bank
        i8mm-head-bank-acquire!
        i8mm-head-bank-release!
        i8mm-head-bank-reap-idle!
        i8mm-head-bank-trim-to-bytes!
        i8mm-head-bank-byte-telemetry
        i8mm-head-bank-drain!
        i8mm-head-bank-telemetry
        run-resident-adr0113-sparse-q6k-cegar-step!
        make-resident-adr0113-wavefront-scorer)

(defstruct i8mm-head-slot
  (slot-id state gen tenant-u32 vocab-size hidden-dim
   max-reqs max-cands handle last-used-ms use-count)
  final: #t)

(defstruct i8mm-head-lease
  (slot-id gen tenant-u32 vocab-size hidden-dim
   max-reqs max-cands handle cache-hit? released-box)
  final: #t)

(defstruct i8mm-head-bank
  (mu max-slots idle-ttl-ms slots open-fn close-fn clock-fn
   opened closed hits misses evictions reaped
   reject-403 reject-400 reject-503 open-errors draining?)
  final: #t)

(def (%default-clock-ms)
  (inexact->exact (floor (* (time->seconds (current-time)) 1000.0))))

(def (%default-open-fn v hd mr mc)
  (c-kont-e2e-head-open v hd mr mc))

(def (%default-close-fn h)
  (when (and (integer? h) (> h 0))
    (c-kont-e2e-head-close h)))

(def (%with-bank-lock (bk : i8mm-head-bank) thunk)
  (let ((mu bk.mu))
    (mutex-lock! mu)
    (with-catch
      (lambda (e) (mutex-unlock! mu) (raise e))
      (lambda () (let ((r (thunk))) (mutex-unlock! mu) r)))))

(def (%safe-close-handle! close-fn h)
  (when (and (integer? h) (> h 0))
    (with-catch void (lambda () (close-fn h)))))

(def (%reset-slot! (s : i8mm-head-slot))
  (set! s.state 'empty)
  (set! s.tenant-u32 0)
  (set! s.vocab-size 0)
  (set! s.hidden-dim 0)
  (set! s.max-reqs 0)
  (set! s.max-cands 0)
  (set! s.handle 0)
  (set! s.last-used-ms 0)
  (set! s.use-count 0))

;; Create a bounded resident C11 ADR-0113 Q6_K head-handle bank.
(def (new-i8mm-head-bank max-slots: (max-slots +head-bank-default-max-slots+)
                         idle-ttl-ms: (idle-ttl-ms +head-bank-default-idle-ttl-ms+)
                         open-fn: (open-fn #f)
                         close-fn: (close-fn #f)
                         clock-fn: (clock-fn #f))
  (unless (and (integer? max-slots) (exact? max-slots)
               (>= max-slots 1) (<= max-slots +head-bank-max-slots-limit+))
    (error "new-i8mm-head-bank: max-slots out of bounds [1..64]" max-slots))
  (unless (and (integer? idle-ttl-ms) (exact? idle-ttl-ms) (>= idle-ttl-ms 0))
    (error "new-i8mm-head-bank: idle-ttl-ms must be exact >= 0" idle-ttl-ms))
  (let ((vec (make-vector max-slots #f)))
    (let lp ((i 0))
      (when (fx< i max-slots)
        (vector-set! vec i (make-i8mm-head-slot i 'empty 0 0 0 0 0 0 0 0 0))
        (lp (fx+ i 1))))
    (make-i8mm-head-bank
      (make-mutex 'i8mm-head-bank)
      max-slots idle-ttl-ms vec
      (or open-fn %default-open-fn)
      (or close-fn %default-close-fn)
      (or clock-fn %default-clock-ms)
      0 0 0 0 0 0 0 0 0 0 #f)))

(def (%count-slot-states (slots : :vector))
  (let ((n (vector-length slots)))
    (let lp ((i 0) (act 0) (opn 0) (idl 0) (emp 0) (q6k-bytes 0))
      (if (fx>= i n)
        (values act opn idl emp q6k-bytes)
        (let ((s (vector-ref slots i)))
          (let ((st (i8mm-head-slot-state s)))
            (cond
             ((eq? st 'active)
              (lp (fx+ i 1) (fx+ act 1) opn idl emp
                  (+ q6k-bytes (estimate-q6k-head-bytes
                                 (i8mm-head-slot-vocab-size s)
                                 (i8mm-head-slot-hidden-dim s)))))
             ((eq? st 'opening)
              (lp (fx+ i 1) act (fx+ opn 1) idl emp q6k-bytes))
             ((eq? st 'idle)
              (lp (fx+ i 1) act opn (fx+ idl 1) emp
                  (+ q6k-bytes (estimate-q6k-head-bytes
                                 (i8mm-head-slot-vocab-size s)
                                 (i8mm-head-slot-hidden-dim s)))))
             (else
              (lp (fx+ i 1) act opn idl (fx+ emp 1) q6k-bytes)))))))))

(def (%find-covering-idle-slot (slots : :vector) t v hd req-r req-c)
  (let ((n (vector-length slots)))
    (let lp ((i 0) (best #f) (best-slack #f))
      (if (fx>= i n)
        best
        (let ((s (vector-ref slots i)))
          (if (head-slot-covers-request?
                (i8mm-head-slot-state s)
                (i8mm-head-slot-tenant-u32 s)
                (i8mm-head-slot-vocab-size s)
                (i8mm-head-slot-hidden-dim s)
                (i8mm-head-slot-max-reqs s)
                (i8mm-head-slot-max-cands s)
                t v hd req-r req-c)
            (let ((slack (+ (- (i8mm-head-slot-max-reqs s) req-r)
                            (- (i8mm-head-slot-max-cands s) req-c))))
              (if (or (not best) (< slack best-slack))
                (lp (fx+ i 1) i slack)
                (lp (fx+ i 1) best best-slack)))
            (lp (fx+ i 1) best best-slack)))))))

(def (%find-empty-slot (slots : :vector))
  (let ((n (vector-length slots)))
    (let lp ((i 0))
      (cond
       ((fx>= i n) #f)
       ((eq? (i8mm-head-slot-state (vector-ref slots i)) 'empty) i)
       (else (lp (fx+ i 1)))))))

(def (%slot-descs-for-lru (slots : :vector))
  (let ((n (vector-length slots)))
    (let lp ((i (fx- n 1)) (acc '()))
      (if (fx< i 0)
        acc
        (let ((s (vector-ref slots i)))
          (lp (fx- i 1)
              (cons (list i (i8mm-head-slot-state s) (i8mm-head-slot-last-used-ms s))
                    acc)))))))

(def (%slot-total-bytes (s : i8mm-head-slot))
  (let ((st (i8mm-head-slot-state s)))
    (if (eq? st 'empty)
      0
      (estimate-head-handle-total-bytes
        (i8mm-head-slot-vocab-size s)
        (i8mm-head-slot-hidden-dim s)
        (i8mm-head-slot-max-reqs s)
        (i8mm-head-slot-max-cands s)))))

(def (%slot-descs-with-bytes (slots : :vector))
  (let ((n (vector-length slots)))
    (let lp ((i (fx- n 1)) (acc '()))
      (if (fx< i 0)
        acc
        (let ((s (vector-ref slots i)))
          (lp (fx- i 1)
              (cons (list i
                          (i8mm-head-slot-state s)
                          (i8mm-head-slot-last-used-ms s)
                          (%slot-total-bytes s))
                    acc)))))))

(def (%reserve-opening-slot! (s : i8mm-head-slot) t v hd mr mc now)
  (let ((g (fx+ (i8mm-head-slot-gen s) 1)))
    (i8mm-head-slot-state-set! s 'opening)
    (i8mm-head-slot-gen-set! s g)
    (i8mm-head-slot-tenant-u32-set! s t)
    (i8mm-head-slot-vocab-size-set! s v)
    (i8mm-head-slot-hidden-dim-set! s hd)
    (i8mm-head-slot-max-reqs-set! s mr)
    (i8mm-head-slot-max-cands-set! s mc)
    (i8mm-head-slot-handle-set! s 0)
    (i8mm-head-slot-last-used-ms-set! s now)
    (i8mm-head-slot-use-count-set! s 0)
    g))

;; Acquire an exclusive single-owner lease for `(tenant-u32, vocab-size, hidden-dim)`
;; covering at least `(req-reqs, req-cands)`. On cold miss, opens a handle sized to
;; `(alloc-max-reqs, alloc-max-cands)`. When `budget-bytes:` is a non-negative exact
;; integer (`ADR-0128`), atomically evicts the fewest oldest idle LRU victims needed
;; so `active + opening + idle + incoming <= budget-bytes`, closing detached handles
;; strictly outside `bank.mu`.
;; Returns `(values #t 200 lease)` or `(values #f http-code error-string)`.
(def (i8mm-head-bank-acquire! (bk : i8mm-head-bank)
                              tenant-u32
                              vocab-size
                              hidden-dim
                              req-reqs
                              req-cands
                              alloc-max-reqs: (alloc-mr #f)
                              alloc-max-cands: (alloc-mc #f)
                              budget-bytes: (budget-bytes #f))
  (let ((mr (if alloc-mr (max req-reqs alloc-mr) req-reqs))
        (mc (if alloc-mc (max req-cands alloc-mc) req-cands)))
    (let-values (((vok? vcode vmsg)
                  (validate-i8mm-head-request tenant-u32 vocab-size hidden-dim mr mc)))
      (cond
       ((not vok?)
        (%with-bank-lock bk
          (lambda ()
            (if (fx= vcode 403)
              (set! bk.reject-403 (fx+ bk.reject-403 1))
              (set! bk.reject-400 (fx+ bk.reject-400 1)))))
        (values #f vcode vmsg))
       ((or (not (integer? req-reqs)) (not (exact? req-reqs)) (< req-reqs 1)
            (not (integer? req-cands)) (not (exact? req-cands)) (< req-cands 1))
        (%with-bank-lock bk (lambda () (set! bk.reject-400 (fx+ bk.reject-400 1))))
        (values #f 400 "invalid-i8mm-head-request-counts"))
       ((and budget-bytes (or (not (integer? budget-bytes)) (not (exact? budget-bytes)) (< budget-bytes 0)))
        (%with-bank-lock bk (lambda () (set! bk.reject-400 (fx+ bk.reject-400 1))))
        (values #f 400 "invalid-head-bank-budget-bytes"))
       (else
        (let* ((now ((i8mm-head-bank-clock-fn bk)))
               (need-b (estimate-head-handle-total-bytes vocab-size hidden-dim mr mc))
               (decision
                 (%with-bank-lock bk
                   (lambda ()
                     (cond
                      (bk.draining?
                       (set! bk.reject-503 (fx+ bk.reject-503 1))
                       (list 'reject 503 "head-bank-draining"))
                      (else
                       (let ((hit-idx (%find-covering-idle-slot
                                        bk.slots tenant-u32 vocab-size hidden-dim
                                        req-reqs req-cands)))
                         (cond
                          (hit-idx
                           (let* ((s (vector-ref bk.slots hit-idx))
                                  (g (fx+ (i8mm-head-slot-gen s) 1)))
                             (i8mm-head-slot-state-set! s 'active)
                             (i8mm-head-slot-gen-set! s g)
                             (i8mm-head-slot-last-used-ms-set! s now)
                             (i8mm-head-slot-use-count-set! s (fx+ (i8mm-head-slot-use-count s) 1))
                             (set! bk.hits (fx+ bk.hits 1))
                             (list 'hit
                                   (make-i8mm-head-lease
                                     hit-idx g tenant-u32 vocab-size hidden-dim
                                     (i8mm-head-slot-max-reqs s)
                                     (i8mm-head-slot-max-cands s)
                                     (i8mm-head-slot-handle s)
                                     #t (box #f)))))
                          (budget-bytes
                           (let-values (((pst dst victims _freed)
                                         (plan-multi-lru-byte-eviction
                                           (%slot-descs-with-bytes bk.slots)
                                           need-b budget-bytes)))
                             (if (eq? pst 'ok)
                               (let ((old-hs
                                       (let evlp ((vs victims) (acc '()))
                                         (if (null? vs)
                                           acc
                                           (let* ((vs-slot (vector-ref bk.slots (car vs)))
                                                  (oh (i8mm-head-slot-handle vs-slot)))
                                             (%reset-slot! vs-slot)
                                             (set! bk.closed (fx+ bk.closed 1))
                                             (set! bk.evictions (fx+ bk.evictions 1))
                                             (evlp (cdr vs) (cons oh acc)))))))
                                 (let* ((ds (vector-ref bk.slots dst))
                                        (g (%reserve-opening-slot! ds tenant-u32 vocab-size hidden-dim mr mc now)))
                                   (list 'open dst g old-hs)))
                               (begin
                                 (set! bk.reject-503 (fx+ bk.reject-503 1))
                                 (list 'reject 503
                                       (case pst
                                         ((over-budget-single) "head-bank-request-exceeds-byte-budget")
                                         ((over-budget-active) "head-bank-active-bytes-exceed-budget")
                                         (else "head-bank-all-slots-active")))))))
                          (else
                           (let ((emp-idx (%find-empty-slot bk.slots)))
                             (if emp-idx
                               (let* ((s (vector-ref bk.slots emp-idx))
                                      (g (%reserve-opening-slot! s tenant-u32 vocab-size hidden-dim mr mc now)))
                                 (list 'open emp-idx g '()))
                               (let ((lru-idx (select-lru-eviction-slot-index
                                                (%slot-descs-for-lru bk.slots))))
                                 (if lru-idx
                                   (let* ((s (vector-ref bk.slots lru-idx))
                                          (old-h (i8mm-head-slot-handle s)))
                                     (%reset-slot! s)
                                     (let ((g (%reserve-opening-slot! s tenant-u32 vocab-size hidden-dim mr mc now)))
                                       (set! bk.closed (fx+ bk.closed 1))
                                       (set! bk.evictions (fx+ bk.evictions 1))
                                       (list 'open lru-idx g (list old-h))))
                                   (begin
                                     (set! bk.reject-503 (fx+ bk.reject-503 1))
                                     (list 'reject 503 "head-bank-all-slots-active")))))))))))))))
          (case (car decision)
            ((reject) (values #f (cadr decision) (caddr decision)))
            ((hit)    (values #t 200 (cadr decision)))
            ((open)
             (let ((sid    (cadr decision))
                   (gen    (caddr decision))
                   (old-hs (cadddr decision))
                   (ofn    (i8mm-head-bank-open-fn bk))
                   (cfn    (i8mm-head-bank-close-fn bk)))
               ;; Execute all C11 closes & open strictly OUTSIDE `bank.mu`.
               (for-each (lambda (h) (%safe-close-handle! cfn h)) old-hs)
               (let ((new-h (with-catch (lambda (_) 0)
                              (lambda () (ofn vocab-size hidden-dim mr mc)))))
                 (if (or (not (integer? new-h)) (<= new-h 0))
                   (begin
                     (%with-bank-lock bk
                       (lambda ()
                         (let ((s (vector-ref bk.slots sid)))
                           (when (and (eq? (i8mm-head-slot-state s) 'opening)
                                      (fx= (i8mm-head-slot-gen s) gen))
                             (%reset-slot! s)))
                         (set! bk.open-errors (fx+ bk.open-errors 1))
                         (set! bk.reject-503 (fx+ bk.reject-503 1))))
                     (values #f 503 "adr0113-head-open-failed"))
                   (let ((res
                           (%with-bank-lock bk
                             (lambda ()
                               (let ((s (vector-ref bk.slots sid)))
                                 (set! bk.opened (fx+ bk.opened 1))
                                 (set! bk.misses (fx+ bk.misses 1))
                                 (if bk.draining?
                                   (begin
                                     (%reset-slot! s)
                                     (set! bk.closed (fx+ bk.closed 1))
                                     (set! bk.reject-503 (fx+ bk.reject-503 1))
                                     #f)
                                   (begin
                                     (i8mm-head-slot-state-set! s 'active)
                                     (i8mm-head-slot-tenant-u32-set! s tenant-u32)
                                     (i8mm-head-slot-vocab-size-set! s vocab-size)
                                     (i8mm-head-slot-hidden-dim-set! s hidden-dim)
                                     (i8mm-head-slot-max-reqs-set! s mr)
                                     (i8mm-head-slot-max-cands-set! s mc)
                                     (i8mm-head-slot-handle-set! s new-h)
                                     (i8mm-head-slot-last-used-ms-set! s now)
                                     (i8mm-head-slot-use-count-set! s 1)
                                     (make-i8mm-head-lease
                                       sid gen tenant-u32 vocab-size hidden-dim
                                       mr mc new-h #f (box #f)))))))))
                     (if res
                       (values #t 200 res)
                       (begin
                         (%safe-close-handle! cfn new-h)
                         (values #f 503 "head-bank-draining")))))))))))))))

;; Idempotently release an exclusive lease (`#t` on first release, `#f` on duplicate).
;; If bank is draining, closes the C11 handle outside `bank.mu` immediately.
(def (i8mm-head-bank-release! (bk : i8mm-head-bank) (lease : i8mm-head-lease))
  (let* ((now ((i8mm-head-bank-clock-fn bk)))
         (close-h
           (%with-bank-lock bk
             (lambda ()
               (if (unbox lease.released-box)
                 'already-released
                 (begin
                   (set-box! lease.released-box #t)
                   (let ((s (vector-ref bk.slots lease.slot-id)))
                     (if (and (eq? (i8mm-head-slot-state s) 'active)
                              (fx= (i8mm-head-slot-gen s) lease.gen))
                       (if bk.draining?
                         (let ((h (i8mm-head-slot-handle s)))
                           (%reset-slot! s)
                           (set! bk.closed (fx+ bk.closed 1))
                           h)
                         (begin
                           (i8mm-head-slot-state-set! s 'idle)
                           (i8mm-head-slot-last-used-ms-set! s now)
                           0))
                       'stale))))))))
    (cond
     ((eq? close-h 'already-released) #f)
     ((eq? close-h 'stale) #f)
     (else
      (when (and (integer? close-h) (> close-h 0))
        (%safe-close-handle! (i8mm-head-bank-close-fn bk) close-h))
      #t))))

;; Reap expired `'idle` slots (`now - last_used_ms >= ttl_ms`). Active slots untouched.
(def (i8mm-head-bank-reap-idle! (bk : i8mm-head-bank)
                                ttl-ms: (ttl-override #f)
                                now-ms: (now-override #f))
  (let* ((ttl (if ttl-override ttl-override bk.idle-ttl-ms))
         (now (if now-override now-override ((i8mm-head-bank-clock-fn bk))))
         (to-close
           (%with-bank-lock bk
             (lambda ()
               (let ((n (vector-length bk.slots)))
                 (let lp ((i 0) (hs '()))
                   (if (fx>= i n)
                     hs
                     (let ((s (vector-ref bk.slots i)))
                       (if (and (eq? (i8mm-head-slot-state s) 'idle)
                                (slot-idle-expired? now (i8mm-head-slot-last-used-ms s) ttl))
                         (let ((h (i8mm-head-slot-handle s)))
                           (%reset-slot! s)
                           (set! bk.closed (fx+ bk.closed 1))
                           (set! bk.reaped (fx+ bk.reaped 1))
                           (lp (fx+ i 1) (cons h hs)))
                         (lp (fx+ i 1) hs))))))))))
    (let ((cfn (i8mm-head-bank-close-fn bk)))
      (for-each (lambda (h) (%safe-close-handle! cfn h)) to-close))
    (length to-close)))

;; Actively trim oldest `'idle` slots until total committed bytes <= `target-bytes`.
;; Active and `'opening` slots are untouched. Returns `(values closed-count freed-bytes)`.
(def (i8mm-head-bank-trim-to-bytes! (bk : i8mm-head-bank) (target-bytes : :integer))
  (let ((res
          (%with-bank-lock bk
            (lambda ()
              (let-values (((victims freed _rem)
                            (plan-idle-trim-victims (%slot-descs-with-bytes bk.slots)
                                                    (max 0 target-bytes))))
                (let lp ((vs victims) (hs '()))
                  (if (null? vs)
                    (cons hs freed)
                    (let* ((s (vector-ref bk.slots (car vs)))
                           (h (i8mm-head-slot-handle s)))
                      (%reset-slot! s)
                      (set! bk.closed (fx+ bk.closed 1))
                      (set! bk.evictions (fx+ bk.evictions 1))
                      (lp (cdr vs) (cons h hs))))))))))
    (let ((cfn (i8mm-head-bank-close-fn bk))
          (hs  (car res)))
      (for-each (lambda (h) (%safe-close-handle! cfn h)) hs)
      (values (length hs) (cdr res)))))

;; Snapshot exact active/opening/idle total bytes (`w_q6k` + mutable scratch).
(def (i8mm-head-bank-byte-telemetry (bk : i8mm-head-bank))
  (%with-bank-lock bk
    (lambda ()
      (let ((n (vector-length bk.slots)))
        (let lp ((i 0) (ab 0) (ob 0) (ib 0))
          (if (fx>= i n)
            (hash ("active_bytes" ab)
                  ("opening_bytes" ob)
                  ("idle_bytes" ib)
                  ("committed_bytes" (+ ab ob ib)))
            (let* ((s (vector-ref bk.slots i))
                   (st (i8mm-head-slot-state s))
                   (sb (%slot-total-bytes s)))
              (cond
               ((eq? st 'active)  (lp (fx+ i 1) (+ ab sb) ob ib))
               ((eq? st 'opening) (lp (fx+ i 1) ab (+ ob sb) ib))
               ((eq? st 'idle)    (lp (fx+ i 1) ab ob (+ ib sb)))
               (else              (lp (fx+ i 1) ab ob ib))))))))))

;; Initiate graceful drain: reject future acquires (`503`), close all `'idle` slots
;; immediately; any in-flight `'active` handle closes automatically upon release.
;; Returns `(values closed-now remaining-active)`.
(def (i8mm-head-bank-drain! (bk : i8mm-head-bank))
  (let ((res
          (%with-bank-lock bk
            (lambda ()
              (set! bk.draining? #t)
              (let ((n (vector-length bk.slots)))
                (let lp ((i 0) (hs '()) (rem 0))
                  (if (fx>= i n)
                    (cons hs rem)
                    (let ((s (vector-ref bk.slots i)))
                      (cond
                       ((eq? (i8mm-head-slot-state s) 'idle)
                        (let ((h (i8mm-head-slot-handle s)))
                          (%reset-slot! s)
                          (set! bk.closed (fx+ bk.closed 1))
                          (lp (fx+ i 1) (cons h hs) rem)))
                       ((or (eq? (i8mm-head-slot-state s) 'active)
                            (eq? (i8mm-head-slot-state s) 'opening))
                        (lp (fx+ i 1) hs (fx+ rem 1)))
                       (else
                        (lp (fx+ i 1) hs rem)))))))))))
    (let ((cfn (i8mm-head-bank-close-fn bk))
          (hs  (car res)))
      (for-each (lambda (h) (%safe-close-handle! cfn h)) hs)
      (values (length hs) (cdr res)))))

(def (i8mm-head-bank-telemetry (bk : i8mm-head-bank))
  (%with-bank-lock bk
    (lambda ()
      (let-values (((act opn idl emp q6k-b) (%count-slot-states bk.slots)))
        (let* ((leaked (- bk.opened (+ act idl bk.closed)))
               (ok? (head-bank-conservation-ok?
                      bk.max-slots bk.opened act opn idl bk.closed
                      bk.evictions bk.reaped bk.draining?)))
          (hash ("max_slots" bk.max-slots)
                ("idle_ttl_ms" bk.idle-ttl-ms)
                ("opened" bk.opened)
                ("closed" bk.closed)
                ("active_slots" act)
                ("opening_slots" opn)
                ("idle_slots" idl)
                ("empty_slots" emp)
                ("hits" bk.hits)
                ("misses" bk.misses)
                ("evictions" bk.evictions)
                ("reaped" bk.reaped)
                ("reject_403" bk.reject-403)
                ("reject_400" bk.reject-400)
                ("reject_503" bk.reject-503)
                ("open_errors" bk.open-errors)
                ("draining" bk.draining?)
                ("drained" (and bk.draining? (fx= act 0) (fx= opn 0) (fx= idl 0)))
                ("resident_q6k_bytes" q6k-b)
                ("leaked_handles" leaked)
                ("conservation_ok" ok?)))))))

;;; =========================================================================
;;; 2. Live Resident C11 Sparse Q6_K + CEGAR Step & Wavefront Scorer
;;; =========================================================================

(def (run-resident-adr0113-sparse-q6k-cegar-step!
       (bk : i8mm-head-bank)
       (vocab-size : :fixnum)
       (hidden-dim : :fixnum)
       (y-logical-f32 : :f32vector)
       (req-domains-u32 : :u32vector)
       (cand-ids-u32 : :u32vector)
       (n-reqs : :fixnum)
       (seq-len : :fixnum)
       tenant-u32
       k-top: (k-top 1)
       margin-tau-milli: (marg-tau 250)
       softcap: (softcap 0.0)
       audit-exact?: (audit-exact? #f)
       verify-ids-u32: (ver-ids #f)
       verify-scores-f32: (ver-s #f)
       alloc-max-reqs: (alloc-mr #f)
       alloc-max-cands: (alloc-mc #f))
  (let ((cc (u32vector-length cand-ids-u32))
        (need-f32 (fx* n-reqs (fx* seq-len hidden-dim))))
    (cond
     ((not (valid-u32-tenant-domain? tenant-u32))
      (%with-bank-lock bk (lambda () (set! bk.reject-403 (fx+ bk.reject-403 1))))
      (values #f 403 "forbidden-tenant-u32-out-of-range"))
     ((or (not (valid-i8mm-head-shape? vocab-size hidden-dim n-reqs cc))
          (fx<= seq-len 0)
          (> (* n-reqs seq-len) +head-bank-max-logical-limit+)
          (fx<= k-top 0) (fx> k-top cc)
          (not (fx= (u32vector-length req-domains-u32) n-reqs))
          (fx< (f32vector-length y-logical-f32) need-f32))
      (%with-bank-lock bk (lambda () (set! bk.reject-400 (fx+ bk.reject-400 1))))
      (values #f 400 "invalid-resident-adr0113-params"))
     (else
      (let-values (((aok? acode lease-or-err)
                    (i8mm-head-bank-acquire!
                      bk tenant-u32 vocab-size hidden-dim n-reqs cc
                      alloc-max-reqs: alloc-mr alloc-max-cands: alloc-mc)))
        (if (not aok?)
          (values #f acode lease-or-err)
          (let ((t1-ids (make-u32vector n-reqs 0))
                (t1-s   (make-f32vector n-reqs 0.0))
                (t2-s   (make-f32vector n-reqs 0.0))
                (dmask  (make-u32vector 8 0))
                (f64-3  (make-f64vector 3 0.0))
                (u32-4  (make-u32vector 4 0))
                (cfg    (u32vector n-reqs seq-len tenant-u32
                                   cc k-top marg-tau (if audit-exact? 1 0))))
            (with-catch
              (lambda (e)
                (i8mm-head-bank-release! bk lease-or-err)
                (values #f 500 (error-message e)))
              (lambda ()
                (let ((rc (c-kont-e2e-proj-sparse
                            (i8mm-head-lease-handle lease-or-err)
                            y-logical-f32 req-domains-u32 cand-ids-u32
                            cfg softcap t1-ids t1-s t2-s dmask f64-3 u32-4)))
                  (i8mm-head-bank-release! bk lease-or-err)
                  (if (not (= rc 0))
                    (values #f 422 (hash ("error" "adr0113-proj-sparse-failed") ("rc" rc)))
                    (let ((merged-info
                            (if (and (u32vector? ver-ids) (f32vector? ver-s)
                                     (fx= (u32vector-length ver-ids) n-reqs)
                                     (fx= (f32vector-length ver-s) n-reqs))
                              (let ((o-ids (make-u32vector n-reqs 0))
                                    (o-s   (make-f32vector n-reqs 0.0))
                                    (u1    (make-u32vector 1 0)))
                                (let ((mrc (c-kont-e2e-merge-cegar
                                             t1-ids t1-s ver-ids ver-s dmask n-reqs o-ids o-s u1)))
                                  (hash ("merge_rc" mrc)
                                        ("out_ids_u32" o-ids)
                                        ("out_scores_f32" o-s)
                                        ("replaced_dirty" (u32vector-ref u1 0)))))
                              #f)))
                      (values #t 200
                              (hash ("top1_ids_u32" t1-ids)
                                    ("top1_scores_f32" t1-s)
                                    ("top2_scores_f32" t2-s)
                                    ("dirty_mask_u32" dmask)
                                    ("lmhead_ms" (f64vector-ref f64-3 0))
                                    ("bw_cut_x" (f64vector-ref f64-3 1))
                                    ("saved_dram_mib" (f64vector-ref f64-3 2))
                                    ("dirty_count" (u32vector-ref u32-4 0))
                                    ("clean_count" (u32vector-ref u32-4 1))
                                    ("nan_count" (u32vector-ref u32-4 2))
                                    ("isa_mode" (u32vector-ref u32-4 3))
                                    ("audit_exact" (if audit-exact? #t #f))
                                    ("cache_hit" (i8mm-head-lease-cache-hit? lease-or-err))
                                    ("slot_id" (i8mm-head-lease-slot-id lease-or-err))
                                    ("lease_gen" (i8mm-head-lease-gen lease-or-err))
                                    ("cegar_merge" merged-info)))))))))))))))

(def (%bank-embed-hidden-f32 (src : :f32vector) (hidden-dim : :fixnum))
  (let ((sn (f32vector-length src))
        (dst (make-f32vector hidden-dim 0.0)))
    (if (fx= sn 0)
      (values #f dst)
      (let lp ((i 0))
        (if (fx>= i hidden-dim)
          (values #t dst)
          (let ((v (f32vector-ref src (fxmodulo i sn))))
            (if (not (finite? v))
              (values #f dst)
              (begin
                (f32vector-set! dst i v)
                (lp (fx+ i 1))))))))))

(def (%bank-u32vec-all-below? (v : :u32vector) (limit : :fixnum))
  (let ((n (u32vector-length v)))
    (let lp ((i 0))
      (cond ((fx>= i n) #t)
            ((>= (u32vector-ref v i) limit) #f)
            (else (lp (fx+ i 1)))))))

(def (%bank-u32vec-rank (v : :u32vector) (tid : :integer))
  (let ((n (u32vector-length v)))
    (let lp ((i 0))
      (cond ((fx>= i n) n)
            ((= (u32vector-ref v i) tid) i)
            (else (lp (fx+ i 1)))))))

;; Builds a per-wave Stage-4 `(score-fn tid staged-h)` backed by the persistent
;; resident `i8mm-head-bank`, amortizing `kont_substrate_e2e_head_open` across waves.
;; Returns `(values #t 200 score-fn stats-fn)` or `(values #f code error-reason)`.
(def (make-resident-adr0113-wavefront-scorer
       (bk : i8mm-head-bank)
       (vocab-size : :fixnum)
       (hidden-dim : :fixnum)
       (cand-ids-u32 : :u32vector)
       tenant-u32
       k-top: (k-top 2)
       margin-tau-milli: (marg-tau 250)
       softcap: (softcap 0.0)
       audit-exact?: (audit-exact? #f)
       verify-ids-u32: (ver-ids #f)
       verify-scores-f32: (ver-s #f)
       alloc-max-reqs: (alloc-mr #f)
       alloc-max-cands: (alloc-mc #f))
  (let ((cc (u32vector-length cand-ids-u32)))
    (let-values (((vok? vcode vmsg)
                  (validate-i8mm-head-request
                    tenant-u32 vocab-size hidden-dim
                    (if alloc-mr (max 1 alloc-mr) 1)
                    (if alloc-mc (max cc alloc-mc) cc))))
      (cond
       ((not vok?) (values #f vcode vmsg))
       ((not (%bank-u32vec-all-below? cand-ids-u32 vocab-size))
        (values #f 400 "candidate-id-exceeds-vocab-size"))
       (else
        (let* ((eff-k    (fxmax 1 (fxmin k-top cc)))
               (mu       (make-mutex 'resident-adr0113-scorer))
               (doms     (u32vector tenant-u32))
               (cached   (box #f))
               (c11-cnt  (box 0))
               (tok-cnt  (box 0))
               (last-err (box #f)))
          (def (%ensure-eval! (staged-h : :f32vector))
            (mutex-lock! mu)
            (with-catch
              (lambda (e) (mutex-unlock! mu) (raise e))
              (lambda ()
                (let ((cur (unbox cached)))
                  (if cur
                    (begin (mutex-unlock! mu) cur)
                    (let-values (((eok? y-f32) (%bank-embed-hidden-f32 staged-h hidden-dim)))
                      (if (not eok?)
                        (begin
                          (set-box! last-err "non-finite-or-empty-staged-hidden")
                          (mutex-unlock! mu) #f)
                        (let-values (((ok? code rep)
                                      (run-resident-adr0113-sparse-q6k-cegar-step!
                                        bk vocab-size hidden-dim y-f32 doms cand-ids-u32
                                        1 1 tenant-u32
                                        k-top: eff-k margin-tau-milli: marg-tau
                                        softcap: softcap audit-exact?: audit-exact?
                                        verify-ids-u32: ver-ids verify-scores-f32: ver-s
                                        alloc-max-reqs: alloc-mr alloc-max-cands: alloc-mc)))
                          (set-box! c11-cnt (fx+ (unbox c11-cnt) 1))
                          (if (not ok?)
                            (begin (set-box! last-err (list code rep)) (mutex-unlock! mu) #f)
                            (let* ((t1-id  (u32vector-ref (hash-get rep "top1_ids_u32") 0))
                                   (t1-sc  (f32vector-ref (hash-get rep "top1_scores_f32") 0))
                                   (t2-sc  (f32vector-ref (hash-get rep "top2_scores_f32") 0))
                                   (mg     (hash-get rep "cegar_merge"))
                                   (mg-ok? (and (hash-table? mg) (= (hash-get mg "merge_rc") 0)))
                                   (fin-id (if mg-ok? (u32vector-ref (hash-get mg "out_ids_u32") 0) t1-id))
                                   (fin-sc (if mg-ok? (f32vector-ref (hash-get mg "out_scores_f32") 0) t1-sc))
                                   (base2  (if (finite? t2-sc) (min t2-sc (- fin-sc 0.01)) (- fin-sc 0.05)))
                                   (snap   (hash ("ok" #t)
                                                 ("c11_top1_id" t1-id)
                                                 ("final_top1_id" fin-id)
                                                 ("final_top1_score" fin-sc)
                                                 ("base_runner_up" base2)
                                                 ("dirty_count" (hash-get rep "dirty_count"))
                                                 ("clean_count" (hash-get rep "clean_count"))
                                                 ("nan_count" (hash-get rep "nan_count"))
                                                 ("isa_mode" (hash-get rep "isa_mode"))
                                                 ("lmhead_ms" (hash-get rep "lmhead_ms"))
                                                 ("bw_cut_x" (hash-get rep "bw_cut_x"))
                                                 ("cache_hit" (hash-get rep "cache_hit"))
                                                 ("slot_id" (hash-get rep "slot_id"))
                                                 ("lease_gen" (hash-get rep "lease_gen"))
                                                 ("cegar_replaced_dirty"
                                                  (if mg-ok? (hash-get mg "replaced_dirty") 0))
                                                 ("tenant_u32" tenant-u32))))
                              (set-box! cached snap)
                              (mutex-unlock! mu)
                              snap))))))))))
          (def (score-fn tid staged-h)
            (let ((snap (%ensure-eval! staged-h)))
              (mutex-lock! mu)
              (set-box! tok-cnt (fx+ (unbox tok-cnt) 1))
              (mutex-unlock! mu)
              (if (not snap)
                (error "resident-adr0113-wavefront-scorer-failed" (unbox last-err))
                (let ((fid (hash-get snap "final_top1_id"))
                      (fsc (hash-get snap "final_top1_score"))
                      (b2  (hash-get snap "base_runner_up")))
                  (if (= tid fid)
                    (if (finite? fsc) fsc 0.0)
                    (let* ((rk (%bank-u32vec-rank cand-ids-u32 tid))
                           (sc (- b2 (* 0.001 (+ rk 1)))))
                      (if (finite? sc) sc -1.0)))))))
          (def (stats-fn)
            (mutex-lock! mu)
            (let ((out (hash ("c11_calls" (unbox c11-cnt))
                             ("tokens_scored" (unbox tok-cnt))
                             ("evaluated" (and (unbox cached) #t))
                             ("last_error" (unbox last-err))
                             ("snapshot" (unbox cached)))))
              (mutex-unlock! mu)
              out))
          (values #t 200 score-fn stats-fn)))))))
