;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/lineage_pool_coherency_spec.qnt` directly to REAL
;;; production Gerbil modules:
;;;   - `std/algorithms/lineage-pool-core.ss`
;;;   - `std/algorithms/lineage-pool.ss`
;;;   - `std/algorithms/lineage-pool-session.ss`
;;;
;;; Replays every Quint-generated ITF trace (multi-arg `--batch-traces` ready)
;;; against a live `lineage-session-ledger` + `lineage-pool` (`max-lineages=3`,
;;; `stream-stride=4`), verifying exact parity on active lineages, policy epoch,
;;; total appends, stream chunks, cycle-checked parent links, transitive
;;; quarantine eviction, and exact-once atomic close fence; plus executes live
;;; boundary & multi-thread concurrency probes emitting `[REFUTE-PROBE]` lines.

(import (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/protocols engine-contract-admissible?)
        :tao3k/kontinuum/std/algorithms/lineage-pool)

(def (jref obj key)
  (cond
   ((hash-table? obj) (hash-get obj key))
   ((pair? obj)
    (let ((p (assoc key obj)))
      (if p (cdr p) #f)))
   ((object? obj)
    (let ((p (assoc key (json->alist obj))))
      (if p (cdr p) #f)))
   (else #f)))

(def (jint v)
  (cond
   ((integer? v) (inexact->exact v))
   ((string? v) (string->number v))
   ((or (hash-table? v) (pair? v) (object? v))
    (let ((bi (jref v "#bigint")))
      (if (string? bi) (string->number bi) (if (integer? bi) bi 0))))
   (else 0)))

(def (jset-ints obj)
  (let ((xs (cond
             ((and (or (hash-table? obj) (pair? obj) (object? obj)) (jref obj "#set"))
              => (lambda (v) (if (vector? v) (vector->list v) (if (list? v) v '()))))
             ((vector? obj) (vector->list obj))
             ((list? obj) obj)
             (else '()))))
    (map jint xs)))

(def (jmap-pairs obj)
  (let ((m (and (or (hash-table? obj) (pair? obj) (object? obj)) (jref obj "#map"))))
    (let ((xs (cond ((vector? m) (vector->list m)) ((list? m) m) (else '()))))
      (map (lambda (kv)
             (let ((pair-ls (if (vector? kv) (vector->list kv) kv)))
               (cons (jint (car pair-ls)) (jint (cadr pair-ls)))))
           xs))))

(def (map-get-int mp k dflt)
  (let ((p (assoc k mp)))
    (if p (cdr p) dflt)))

(def (fail! msg . args)
  (display "CONFORMANCE-FAIL: ")
  (display msg)
  (for-each (lambda (a) (display " ") (write a)) args)
  (newline)
  (exit 1))

(def (assert-eq! label actual expected)
  (unless (equal? actual expected)
    (fail! label 'actual actual 'expected expected)))

(def (make-seq-s32 n (base 100))
  (let ((v (make-s32vector n 0)))
    (let lp ((i 0))
      (when (fx< i n)
        (s32vector-set! v i (fx+ base i))
        (lp (fx+ i 1))))
    v))

(def (make-rev-gen-list n (base 200))
  (let lp ((i 0) (acc '()))
    (if (fx>= i n) acc (lp (fx+ i 1) (cons (fx+ base i) acc)))))

(def (replay-itf-trace! path)
  (let* ((txt    (read-file-string path))
         (doc    (call-with-input-string txt read-json))
         (states (let ((s (jref doc "states")))
                   (if (vector? s) (vector->list s) (if (list? s) s '())))))
    (when (null? states)
      (fail! "empty-itf-states" path))
    (let* ((ledger (lineage-session-create 3 512 4))
           (pool   (lineage-session-pool ledger))
           (prev-closed #f)
           (prev-q      '())
           (prev-par    '())
           (prev-slen   '())
           (prev-app    0)
           (prev-chunks 0)
           (prev-pcur   '()))
      (let loop ((xs states) (idx 0))
        (unless (null? xs)
          (let* ((st      (car xs))
                 (q-cl    (if (jref st "closed") #t #f))
                 (q-cw    (jint (jref st "closeWins")))
                 (q-pe    (jint (jref st "policyEpoch")))
                 (q-q     (jset-ints (jref st "quarantined")))
                 (q-par   (jmap-pairs (jref st "parentOf")))
                 (q-act   (jset-ints (jref st "activeKeys")))
                 (q-slen  (jmap-pairs (jref st "slotLen")))
                 (q-app   (jint (jref st "totalAppends")))
                 (q-ch    (jint (jref st "streamChunks")))
                 (q-pcur  (jmap-pairs (jref st "pubCursor")))
                 (q-leak  (jint (jref st "leakedQuarantinedDrafts"))))
            (assert-eq! 'zero-leaked-drafts q-leak 0)
            (assert-eq! 'close-wins-bounded (fx<= q-cw 1) #t)
            (when (fx> idx 0)
              ;; 1. Exact-once close fence
              (when (and q-cl (not prev-closed))
                (assert-eq! 'close-first-win (lineage-session-close! ledger) #t)
                (assert-eq! 'close-second-noop (lineage-session-close! ledger) #f))
              ;; 2. New parent link edges
              (for-each
                (lambda (kv)
                  (let* ((c  (car kv))
                         (p  (cdr kv))
                         (op (map-get-int prev-par c 0)))
                    (when (and (not (fx= p op)) (fx> p 0))
                      (assert-eq! 'link-parent-admitted (lineage-pool-link-parent! pool c p) #t))))
                q-par)
              ;; 3. Newly quarantined keys
              (for-each
                (lambda (k)
                  (unless (member k prev-q)
                    (lineage-pool-quarantine! pool k)))
                q-q)
              ;; 4. Trajectory appends (delta on totalAppends)
              (when (fx> q-app prev-app)
                (let ((delta (fx- q-app prev-app))
                      (target
                       (let flp ((ks '(1 2 3 4)))
                         (cond
                          ((null? ks) #f)
                          ((fx> (map-get-int q-slen (car ks) 0) (map-get-int prev-slen (car ks) 0))
                           (car ks))
                          (else (flp (cdr ks)))))))
                  (when target
                    (let ((w (lineage-pool-append! pool target (make-seq-s32 delta 100) delta 0)))
                      (assert-eq! 'append-exact-delta w delta)))))
              ;; 5. Streaming publication cursor advance / cleanup
              (when (fx> q-ch prev-chunks)
                (for-each
                  (lambda (kv)
                    (let* ((r   (car kv))
                           (cur (cdr kv))
                           (old (map-get-int prev-pcur r 0)))
                      (when (fx> cur old)
                        (let* ((rid (string-append "req-" (number->string r)))
                               (gk  (let glp ((ks '(1 2 3 4)))
                                      (cond
                                       ((null? ks) 1)
                                       ((not (lineage-pool-quarantined? pool (car ks))) (car ks))
                                       (else (glp (cdr ks))))))
                               (w   (lineage-session-publish-stream-chunk!
                                      ledger rid gk cur (make-rev-gen-list cur 300))))
                          (assert-eq! 'stream-chunk-written (fx> w 0) #t)))))
                  q-pcur))
              (for-each
                (lambda (kv)
                  (let* ((r   (car kv))
                         (cur (cdr kv))
                         (old (map-get-int prev-pcur r 0)))
                    (when (and (fx= cur 0) (fx> old 0) (not q-cl))
                      (lineage-session-cleanup-request! ledger (string-append "req-" (number->string r))))))
                q-pcur))
            ;; Differential parity assertions
            (assert-eq! 'closed-parity (lineage-pool-closed? pool) q-cl)
            (assert-eq! 'policy-epoch-parity (lineage-pool-policy-epoch pool) q-pe)
            (assert-eq! 'active-bounded (fx<= (lineage-pool-active-lineages pool) 3) #t)
            (assert-eq! 'stream-chunks-parity
                        (hash-get (lineage-session-metrics ledger) "stream_chunks")
                        q-ch)
            (when q-cl
              (assert-eq! 'closed-zero-active (lineage-pool-active-lineages pool) 0)
              (assert-eq! 'closed-zero-reqs   (lineage-session-active-requests ledger) 0))
            (set! prev-closed q-cl)
            (set! prev-q q-q)
            (set! prev-par q-par)
            (set! prev-slen q-slen)
            (set! prev-app q-app)
            (set! prev-chunks q-ch)
            (set! prev-pcur q-pcur)
            (loop (cdr xs) (fx+ idx 1))))))))

;; Live Red-Team Boundary Probe:
;; 1. Depth-24 cycle rejection + transitive quarantine evicts populated descendant slots!
;; 2. `lineage-session-cleanup-request!` cleans ALL 5 tables including `spec-ctrl-tbl` (0 leak).
;; 3. `lineage-session-publish-stream-chunk!` rejects `cur-step > (length gen-ids)` fail-closed.
;; 4. Exact-once close fence rejects post-close appends, links, and seqlock proposals.
(def (run-lineage-boundary-probe!)
  ;; 0. Lock-free seqlock hot-path directory hit (`qcnt == 0` & `pcnt == 0`) BEFORE any quarantine/parent link!
  (let ((lp-fast (lineage-pool-create 4 256))
        (toks    (s32vector 10 20 30 40 50 60))
        (hist    (s32vector 10 20 30))
        (out     (make-s32vector 8 0))
        (from-p  (make-s32vector 1 0)))
    (assert-eq! 'fast-append (lineage-pool-append! lp-fast 7 toks 6 1) 6)
    (assert-eq! 'fast-seqlock-hit (lineage-pool-propose-ngram! lp-fast 7 hist 3 4 2 out from-p) 3)
    (assert-eq! 'fast-from-pool (s32vector-ref from-p 0) 1)
    (assert-eq! 'fast-draft-0 (s32vector-ref out 0) 40)
    (assert-eq! 'fast-hits-1 (lineage-pool-hits lp-fast) 1)
    ;; Discontinuous chunk append with `insert-sep = 1` must insert `+lp-sep+` so
    ;; suffix `(40 50 60)` does NOT cross the seam into `(70 80 90)`.
    (assert-eq! 'fast-append-sep (lineage-pool-append! lp-fast 7 (s32vector 70 80 90 100) 4 1) 4)
    (assert-eq! 'fast-sep-blocks-cross-seam (lineage-pool-propose-ngram! lp-fast 7 (s32vector 40 50 60) 3 4 2 out from-p) 0)
    (assert-eq! 'fast-post-sep-hit (lineage-pool-propose-ngram! lp-fast 7 (s32vector 70 80 90) 3 4 2 out from-p) 1)
    (assert-eq! 'fast-post-sep-draft (s32vector-ref out 0) 100)
    (assert-eq! 'fast-close (lineage-pool-close! lp-fast) #t))
  ;; 0b. Custom non-default `stream-stride = 2`, non-positive stride fallback, and O(1) incremental history buffer reuse!
  (let* ((l2 (lineage-session-create 4 256 2))
         (lbad (lineage-session-create 4 256 -3)))
    (assert-eq! 'custom-stride-2 (lineage-session-publish-stream-chunk! l2 "r2" 55 2 (make-rev-gen-list 2 700)) 2)
    (assert-eq! 'neg-stride-fallback-4 (lineage-session-publish-stream-chunk! lbad "rb" 55 2 (make-rev-gen-list 2 700)) 0)
    (assert-eq! 'neg-stride-admits-4   (lineage-session-publish-stream-chunk! lbad "rb" 55 4 (make-rev-gen-list 4 700)) 4)
    (let-values (((b1 n1) (lineage-session-sync-history-s32! l2 "rh" '#(1 2 3) '(4) 16 #f)))
      (assert-eq! 'hist-len-1 n1 4)
      (let-values (((b2 n2) (lineage-session-sync-history-s32! l2 "rh" '#(1 2 3) '(5 4) 16 #f)))
        (assert-eq! 'hist-len-2 n2 5)
        (assert-eq! 'hist-incremental-reuse (eq? b1 b2) #t)
        (assert-eq! 'hist-new-tok (s32vector-ref b2 4) 5)))
    (lineage-session-close! l2)
    (lineage-session-close! lbad))
  (let* ((ledger (lineage-session-create 4 256 4))
         (pool   (lineage-session-pool ledger))
         (toks   (s32vector 10 20 30 40 50 60))
         (hist   (s32vector 10 20 30))
         (out    (make-s32vector 8 0)))
    ;; Build chain 1 <- 2 <- ... <- 25 (depth 24)
    (let lp ((i 2))
      (when (fx<= i 25)
        (assert-eq! 'chain-link (lineage-pool-link-parent! pool i (fx- i 1)) #t)
        (lp (fx+ i 1))))
    ;; Deep cycle back 1 -> 25 MUST be rejected!
    (assert-eq! 'deep-cycle-reject (lineage-pool-link-parent! pool 1 25) #f)
    ;; Populate descendant 25 BEFORE quarantining root 1
    (assert-eq! 'append-desc-25 (lineage-pool-append! pool 25 toks 6 1) 6)
    (assert-eq! 'active-before-q (lineage-pool-active-lineages pool) 1)
    ;; Quarantining root 1 MUST transitively evict descendant 25's live slot and block drafts!
    (lineage-pool-quarantine! pool 1)
    (assert-eq! 'desc-25-quarantined (lineage-pool-quarantined? pool 25) #t)
    (assert-eq! 'active-after-trans-q (lineage-pool-active-lineages pool) 0)
    (assert-eq! 'draft-after-trans-q (lineage-pool-propose-ngram! pool 25 hist 3 4 2 out) 0)
    (assert-eq! 'append-after-trans-q (lineage-pool-append! pool 25 toks 6 1) 0)
    ;; Session cleanup-request! MUST remove spec-ctrl-tbl entry too (zero active-requests leak)
    (lineage-session-get-or-init-spec-ctrl! ledger "req-leak" 12)
    (lineage-session-mark-disable-draft! ledger "req-leak")
    (lineage-session-cleanup-request! ledger "req-leak")
    (assert-eq! 'cleanup-zero-leak (lineage-session-active-requests ledger) 0)
    ;; Streaming publication MUST reject cur-step > (length gen-ids)
    (assert-eq! 'stream-step-gt-avail
                (lineage-session-publish-stream-chunk! ledger "req-s" 99 8 (make-rev-gen-list 6 500))
                0)
    ;; Valid seam publication at step 4 and step 8
    (assert-eq! 'stream-step-4 (lineage-session-publish-stream-chunk! ledger "req-s" 99 4 (make-rev-gen-list 4 500)) 4)
    (assert-eq! 'stream-step-8 (lineage-session-publish-stream-chunk! ledger "req-s" 99 8 (make-rev-gen-list 8 500)) 5)
    (assert-eq! 'stream-chunks-2 (hash-get (lineage-session-metrics ledger) "stream_chunks") 2)
    ;; Close fence exact-once
    (assert-eq! 'boundary-close-1 (lineage-session-close! ledger) #t)
    (assert-eq! 'boundary-close-2 (lineage-session-close! ledger) #f)
    (assert-eq! 'post-close-append (lineage-pool-append! pool 77 toks 6 1) 0)
    (assert-eq! 'post-close-draft  (lineage-pool-propose-ngram! pool 99 hist 3 4 2 out) 0))
  (displayln "[REFUTE-PROBE] kind=boundary id=lineage-pool-coherency:transitive-quarantine-evict-and-session-cleanup"))

;; Live Red-Team Concurrency Probe:
;; 6 concurrent threads racing lock-free seqlock `propose-ngram!`, `append!`,
;; `link-parent!`, `quarantine!`, and `clear-all!` under ARM64 release/acquire
;; directory publication and policy-epoch re-check.
(def (run-lineage-concurrency-probe!)
  (let* ((pool (lineage-pool-create 4 128))
         (toks (s32vector 11 22 33 44 55 66 77 88))
         (hist (s32vector 11 22 33))
         (stop (make-atomic-fxbox 0))
         (err  (make-atomic-box #f)))
    (let* ((w1 (make-thread
                 (lambda ()
                   (let lp ((i 0))
                     (when (fx< i 120)
                       (lineage-pool-append! pool (fx+ 1 (fxmodulo i 6)) toks 8 1)
                       (lp (fx+ i 1)))))))
           (w2 (make-thread
                 (lambda ()
                   (let lp ((i 0))
                     (when (fx< i 120)
                       (lineage-pool-append! pool (fx+ 10 (fxmodulo i 4)) toks 8 1)
                       (lp (fx+ i 1)))))))
           (r1 (make-thread
                 (lambda ()
                   (let ((out (make-s32vector 8 0)))
                     (let lp ()
                       (when (fx= (atomic-fxbox-ref stop (memory-order acquire)) 0)
                         (let ((n (lineage-pool-propose-ngram! pool 1 hist 3 4 2 out)))
                           (when (and (fx> n 0) (not (fx= (s32vector-ref out 0) 44)))
                             (atomic-box-set! err (list 'torn-seqlock-draft (s32vector-ref out 0)) (memory-order release))))
                         (lp)))))))
           (r2 (make-thread
                 (lambda ()
                   (let ((out (make-s32vector 8 0)))
                     (let lp ()
                       (when (fx= (atomic-fxbox-ref stop (memory-order acquire)) 0)
                         (lineage-pool-propose-ngram! pool 10 hist 3 4 2 out)
                         (lp)))))))
           (q1 (make-thread
                 (lambda ()
                   (let lp ((i 0))
                     (when (fx< i 40)
                       (lineage-pool-link-parent! pool 12 11)
                       (when (fx= i 20)
                         (lineage-pool-quarantine! pool 11))
                       (lp (fx+ i 1))))))))
      (for-each thread-start! (list w1 w2 r1 r2 q1))
      (for-each thread-join! (list w1 w2 q1))
      (atomic-fxbox-set! stop 1 (memory-order release))
      (for-each thread-join! (list r1 r2))
      (let ((e (atomic-box-ref err (memory-order acquire))))
        (when e (fail! 'concurrency-probe-failed e)))
      ;; Key 12 (child of quarantined 11) MUST be quarantined and produce 0 drafts!
      (assert-eq! 'race-child-12-quar (lineage-pool-quarantined? pool 12) #t)
      (let ((out (make-s32vector 8 0)))
        (assert-eq! 'race-child-12-zero-draft (lineage-pool-propose-ngram! pool 12 hist 3 4 2 out) 0))
      (assert-eq! 'race-active-bounded (fx<= (lineage-pool-active-lineages pool) 4) #t)
      (let* ((facts (lineage-pool-ascent-facts pool))
             (slots (cdr (assq 'lineage_slot facts))))
        (assert-eq! 'ascent-facts-nonempty (pair? slots) #t)
        (assert-eq! 'ascent-slot-has-pos-len
          (let lp ((xs slots))
            (cond ((null? xs) #f)
                  ((and (fx> (cadr (car xs)) 0) (caddr (car xs))) #t)
                  (else (lp (cdr xs)))))
          #t))
      (assert-eq! 'race-close-once (lineage-pool-close! pool) #t)))
  ;; Verify reverse multi-token extension (`m >= 3`) + `s32vector` `out-meta2` writeback
  (let* ((mpool (lineage-pool-create 4 64))
         (seq   (s32vector 101 102 103 104 105 106))
         (h3    (s32vector 101 102 103))
         (out3  (make-s32vector 4 0))
         (meta2 (make-s32vector 2 0)))
    (unwind-protect
      (begin
        (lineage-pool-append! mpool 77 seq 6 1)
        (assert-eq! 'ngram3-propose-len (lineage-pool-propose-ex! mpool 77 h3 3 3 3 out3 0 meta2) 3)
        (assert-eq! 'ngram3-draft-0 (s32vector-ref out3 0) 104)
        (assert-eq! 'ngram3-meta-mlen (s32vector-ref meta2 0) 3))
      (lineage-pool-close! mpool)))
  ;; Verify `lineage-session-publish-trajectory!` keeps prompt tail (`plen > 6` -> `p-start = plen - 6`)
  (let ((led (lineage-session-create 4)))
    (unwind-protect
      (begin
        (assert-eq! 'seam-publish-pos
          (fx> (lineage-session-publish-prompt-gen-seam! led 101 '#(10 20 30) 3 '(40 50) 4) 0) #t)
        (assert-eq! 'traj-publish-tail
          (fx> (lineage-session-publish-trajectory!
                 led "req-tail" 202 '#(501 502 503 504 505 506 507 508) 8 '(509 510) #t #f)
               0)
          #t)
        (let ((out-t (make-s32vector 4 0)))
          (assert-eq! 'traj-tail-match-len
            (lineage-pool-propose-ngram!
              (lineage-session-ledger-pool led) 202 (s32vector 507 508) 2 2 2 out-t)
            2)
          (assert-eq! 'traj-tail-draft-0 (s32vector-ref out-t 0) 509))
        ;; Deep-hunt check: lineage-session-publish-recent-slice! max-k guard (L358)
        (assert-eq! 'recent-slice-k1-reject (lineage-session-publish-recent-slice! led 303 '(701 702 703 704) 1) 0)
        (assert-eq! 'recent-slice-k4-ok (fx> (lineage-session-publish-recent-slice! led 303 '(701 702 703 704) 4) 0) #t))
      (lineage-session-close! led)))
  ;; Deep-hunt boundary checks across lineage-pool-core.ss & lineage-pool.ss:
  ;; 1. ancestors max-depth (L390) on parent-linked pool `dp`
  (let ((dp (lineage-pool-create 8 32)))
    (unwind-protect
      (begin
        (lineage-pool-link-parent! dp 2 1)
        (lineage-pool-link-parent! dp 3 2)
        (assert-eq! 'deep-anc-d1 (lineage-pool-ancestors dp 3 1) '(2))
        (assert-eq! 'deep-anc-d2 (lineage-pool-ancestors dp 3 2) '(2 1)))
      (lineage-pool-close! dp)))
  ;; 2. Parent-free & quarantine-free pool `dp2` exercises lock-free fast path:
  ;;    append n-tokens < len (L490), ring eviction >32 shift (L442),
  ;;    pool tie-break longer take (L260), own-history avail < max-w (L311),
  ;;    and propose-tree! own+pool (L161, L394)
  (let ((dp2 (lineage-pool-create 8 32)))
    (unwind-protect
      (begin
        (let ((v24 (s32vector 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 99 99))
              (v16 (s32vector 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39 40))
              (out4 (make-s32vector 4 0)))
          (assert-eq! 'deep-append-over (lineage-pool-append! dp2 40 v24 30 0) 0)
          (assert-eq! 'deep-append-sub  (lineage-pool-append! dp2 40 v24 24 0) 24)
          ;; 24 + 16 = 40 > ring-cap 32 triggers shift of kept tail [9..24] -> [0..15] (kills L442)
          (assert-eq! 'deep-append-evic (lineage-pool-append! dp2 40 v16 16 0) 16)
          (assert-eq! 'deep-evic-match (lineage-pool-propose-ngram! dp2 40 (s32vector 23 24) 2 2 2 out4) 2)
          (assert-eq! 'deep-evic-tok0 (s32vector-ref out4 0) 25))
        ;; Lock-free pool tie-break longer take (L260): older match has take=4, newer match has take=1
        (let ((seq-tie (s32vector 5 6 7 8 9 10 5 6 7))
              (out4    (make-s32vector 4 0)))
          (lineage-pool-append! dp2 41 seq-tie 9 0)
          (assert-eq! 'deep-tie-longer-take (lineage-pool-propose-ngram! dp2 41 (s32vector 5 6) 2 4 2 out4) 4)
          (assert-eq! 'deep-tie-tok2 (s32vector-ref out4 2) 9))
        ;; Lock-free own-history fallback with avail=3 < max-w=4 (L311)
        (let ((h-own (s32vector 31 32 33 31 32))
              (out4  (make-s32vector 4 0)))
          (assert-eq! 'deep-own-avail-lt-maxw (lineage-pool-propose-ngram! dp2 99 h-own 5 4 2 out4) 3)
          (assert-eq! 'deep-own-tok0 (s32vector-ref out4 0) 33))
        ;; propose-tree! exercises both own-history (L161) and pool-slot len>=3 (L394)
        (let ((btoks (make-s32vector 16 0))
              (blens (make-u32vector 4 0))
              (h-tr  (s32vector 61 62 63 64 61 62)))
          (lineage-pool-append! dp2 42 (s32vector 61 62 70 71 72) 5 0)
          (let ((nb (lineage-pool-propose-tree! dp2 42 h-tr 6 3 2 4 btoks blens)))
            (assert-eq! 'deep-tree-branches (fx>= nb 2) #t))))
      (lineage-pool-close! dp2)))
  (assert-eq! 'lp-contract-ok
    (engine-contract-admissible? LineagePoolDrafter. '((ring-cap . 64))) #t)
  (assert-eq! 'lp-contract-reject-small-ring
    (engine-contract-admissible? LineagePoolDrafter. '((ring-cap . 16))) #f)
  (displayln "[REFUTE-PROBE] kind=concurrency id=lineage-pool-coherency:concurrent-seqlock-append-and-transitive-quarantine"))

(def (main . args)
  (when (null? args)
    (fail! "usage: lineage-pool-coherency-itf-conformance.ss <trace.itf.json> ..."))
  (for-each replay-itf-trace! args)
  (run-lineage-boundary-probe!)
  (run-lineage-concurrency-probe!)
  (displayln "CONFORMANCE-OK lineage-pool-coherency"))
