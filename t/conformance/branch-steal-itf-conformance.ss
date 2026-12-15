;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Anti-Confirmation-Bias ITF Differential Conformance Oracle:
;;; Replays concrete Quint ITF JSON trajectories generated from
;;; `dev/proofs/quint/emmu_kv_branch_steal_table_lifecycle_spec.qnt`
;;; directly against the REAL production Gerbil Scheme implementation
;;; `:tao3k/kontinuum/runtime/emmu-kv/branch-steal-table`.
;;;
;;; Verifies every slot's 64-bit packed word (`state`, `dirty`, `gen`, `epoch`),
;;; completed `resultVal`, `closed` destroy fence, all 6 atomic/locked counters
;;; (`local-qsbr-pins`, `parked-total`, `steals-ok`, `steals-rejected`,
;;; `results-ok`, `reclaimed-expired`), and 44-bit/32-bit overflow firewalls.

(import (only-in :std/encoding/json/util read-json json->alist)
        (only-in :tao3k/kontinuum/std/contracts/protocols engine-contract-admissible?)
        :tao3k/kontinuum/runtime/emmu-kv/branch-steal-table)

(def +num-slots+ 4)
(def +dummy-root32+ (make-u8vector 32 #x5A))

(def (jref obj key (default #f))
  (let* ((al (if (pair? obj) obj (json->alist obj)))
         (p  (assoc key al)))
    (if p (cdr p) default)))

(def (itf-int x)
  (cond
    ((integer? x) x)
    ((or (pair? x) (object? x))
     (let ((bi (jref x "#bigint" #f)))
       (if bi (string->number bi) (error "Unexpected ITF int object" x))))
    (else (error "Expected ITF int" x))))

(def (itf-slots-vec st)
  (let* ((m     (jref st "slots"))
         (pairs (jref m "#map" '()))
         (vec   (make-vector +num-slots+ #f)))
    (for-each
     (lambda (kv)
       (let ((k (itf-int (car kv)))
             (v (cadr kv)))
         (when (and (fx>= k 0) (fx< k +num-slots+))
           (vector-set! vec k v))))
     pairs)
    vec))

(def (slot-st s)    (itf-int (jref s "st")))
(def (slot-dirty s) (if (jref s "dirty") 1 0))
(def (slot-gen s)   (itf-int (jref s "gen")))
(def (slot-ep s)    (itf-int (jref s "epoch")))
(def (slot-dl s)    (itf-int (jref s "deadline")))
(def (slot-rval s)  (itf-int (jref s "resultVal")))

(def (slot-eq? a b)
  (and (fx= (slot-st a) (slot-st b))
       (fx= (slot-dirty a) (slot-dirty b))
       (fx= (slot-gen a) (slot-gen b))
       (fx= (slot-ep a) (slot-ep b))
       (fx= (slot-dl a) (slot-dl b))
       (fx= (slot-rval a) (slot-rval b))))

(def (stat-ref al k)
  (let ((p (assq k al)))
    (if p (cdr p) (error "Missing stat key" k))))

(def (assert-table-match! step-idx st tbl)
  (let* ((exp-closed (jref st "closed"))
         (exp-slots  (itf-slots-vec st))
         (stats      (bs-table-stats tbl))
         (checks
          (list
           (list 'closed           exp-closed                              (bs-table-destroyed? tbl))
           (list 'localQsbrPins    (itf-int (jref st "localQsbrPins"))     (stat-ref stats 'local-qsbr-pins))
           (list 'parkedTotal      (itf-int (jref st "parkedTotal"))       (stat-ref stats 'parked-total))
           (list 'stealsOk         (itf-int (jref st "stealsOk"))          (stat-ref stats 'steals-ok))
           (list 'stealsRejected   (itf-int (jref st "stealsRejected"))    (stat-ref stats 'steals-rejected))
           (list 'resultsOk        (itf-int (jref st "resultsOk"))         (stat-ref stats 'results-ok))
           (list 'reclaimedExpired (itf-int (jref st "reclaimedExpired"))  (stat-ref stats 'reclaimed-expired)))))
    (for-each
     (lambda (chk)
       (let ((fld (car chk)) (e (cadr chk)) (a (caddr chk)))
         (unless (equal? e a)
           (displayln "CONFORMANCE_MISMATCH step=" step-idx
                      " field=" fld " expected=" e " actual=" a)
           (exit 1))))
     checks)
    (do ((i 0 (fx+ i 1))) ((fx>= i +num-slots+))
      (let* ((es  (vector-ref exp-slots i))
             (w   (bs-slot-word tbl i))
             (ast (bs-word-state w))
             (ad  (bs-word-dirty w))
             (ag  (bs-word-gen w))
             (ae  (bs-word-epoch w)))
        (unless (and (fx= ast (slot-st es))
                     (fx= ad  (slot-dirty es))
                     (fx= ag  (slot-gen es))
                     (=   ae  (slot-ep es)))
          (displayln "CONFORMANCE_SLOT_MISMATCH step=" step-idx " slot=" i
                     " exp=(" (slot-st es) "," (slot-dirty es) "," (slot-gen es) "," (slot-ep es) ")"
                     " act=(" ast "," ad "," ag "," ae ")")
          (exit 1))
        (when (fx= (slot-st es) +bs-state-completed+)
          (let-values (((rst rval rdig) (bs-slot-result tbl i)))
            (unless (and (fx= rst +bs-state-completed+) (fx= rval (slot-rval es)))
              (displayln "CONFORMANCE_RESULT_MISMATCH step=" step-idx " slot=" i
                         " exp=" (slot-rval es) " act=" rval " st=" rst)
              (exit 1))))))))

(def (probe-overflow-firewalls! step-idx tbl)
  ;; Verify real 44-bit epoch & 32-bit result firewalls fail closed with ZERO mutation.
  (let-values (((st1 _w1) (bs-slot-park! tbl 0 1 (+ +bs-max-epoch+ 1) 0 0 0 +dummy-root32+)))
    (unless (fx= st1 +bs-st-not-found+)
      (displayln "CONFORMANCE_EPOCH_OVERFLOW_ACCEPTED step=" step-idx " st=" st1)
      (exit 1)))
  (let-values (((st2 _w2) (bs-slot-park! tbl 0 1 -1 0 0 0 +dummy-root32+)))
    (unless (fx= st2 +bs-st-not-found+)
      (displayln "CONFORMANCE_NEG_EPOCH_ACCEPTED step=" step-idx " st=" st2)
      (exit 1)))
  (let-values (((st3 _w3) (bs-slot-accept-result! tbl 0 0 0 0 (+ #xFFFFFFFF 1) 0)))
    (unless (fx= st3 +bs-st-not-found+)
      (displayln "CONFORMANCE_RESULT_OVERFLOW_ACCEPTED step=" step-idx " st=" st3)
      (exit 1)))
  (let-values (((st4 _w4) (bs-slot-complete-local! tbl 0 0 0 0 -1 0)))
    (unless (fx= st4 +bs-st-not-found+)
      (displayln "CONFORMANCE_NEG_RESULT_ACCEPTED step=" step-idx " st=" st4)
      (exit 1))))

(def (replay-step! step-idx prev cur tbl)
  (let* ((p-closed  (jref prev "closed"))
         (c-closed  (jref cur "closed"))
         (p-parked  (itf-int (jref prev "parkedTotal")))
         (c-parked  (itf-int (jref cur "parkedTotal")))
         (p-steal   (itf-int (jref prev "stealsOk")))
         (c-steal   (itf-int (jref cur "stealsOk")))
         (p-srej    (itf-int (jref prev "stealsRejected")))
         (c-srej    (itf-int (jref cur "stealsRejected")))
         (p-resume  (itf-int (jref prev "localResumesOk")))
         (c-resume  (itf-int (jref cur "localResumesOk")))
         (p-res     (itf-int (jref prev "resultsOk")))
         (c-res     (itf-int (jref cur "resultsOk")))
         (p-recl    (itf-int (jref prev "reclaimedExpired")))
         (c-recl    (itf-int (jref cur "reclaimedExpired")))
         (p-slots   (itf-slots-vec prev))
         (c-slots   (itf-slots-vec cur))
         (changed   (let lp ((i 0) (acc '()))
                      (if (fx>= i +num-slots+)
                        (reverse acc)
                        (if (slot-eq? (vector-ref p-slots i) (vector-ref c-slots i))
                          (lp (fx+ i 1) acc)
                          (lp (fx+ i 1) (cons i acc)))))))
    (cond
      ;; 1. destroyTable (first time)
      ((and (not p-closed) c-closed)
       (bs-table-destroy! tbl))
      ;; 2. Post-destroy no-op / idempotent destroy
      ((and p-closed c-closed)
       (bs-table-destroy! tbl)
       (probe-overflow-firewalls! step-idx tbl))
      ;; 3. reclaimExpired (one or more STOLEN_REMOTE -> ABORTED)
      ((fx> c-recl p-recl)
       (let ((now-ns (let lp ((xs changed) (mx 0))
                       (if (null? xs)
                         mx
                         (lp (cdr xs) (max mx (slot-dl (vector-ref p-slots (car xs)))))))))
         (let ((got (bs-table-reclaim-expired! tbl now-ns)))
           (unless (fx= got (fx- c-recl p-recl))
             (displayln "CONFORMANCE_RECLAIM_COUNT_MISMATCH step=" step-idx
                        " expected=" (fx- c-recl p-recl) " actual=" got " now=" now-ns)
             (exit 1)))))
      ;; 4. Rejected trySteal (no slot changed, stealsRejected++)
      ((fx> c-srej p-srej)
       (let ((idx (let lp ((i 0))
                    (cond
                      ((fx>= i +num-slots+) 0)
                      ((let ((s (vector-ref p-slots i)))
                         (or (not (fx= (slot-st s) +bs-state-parked+))
                             (fx= (slot-dirty s) 1)))
                       i)
                      (else (lp (fx+ i 1)))))))
         (let* ((ps (vector-ref p-slots idx))
                (cur-ep (if (and (fx= (slot-st ps) +bs-state-parked+) (fx= (slot-dirty ps) 0))
                          (+ (slot-ep ps) 1)
                          0)))
           (let-values (((st _w _b _pk _mc _bc _r) (bs-slot-try-steal! tbl idx cur-ep 100)))
             (when (fx= st +bs-st-ok+)
               (displayln "CONFORMANCE_REJECTED_STEAL_SUCCEEDED step=" step-idx " slot=" idx)
               (exit 1))))))
      ;; 5. Single-slot state mutation
      ((and (pair? changed) (null? (cdr changed)))
       (let* ((i  (car changed))
              (ps (vector-ref p-slots i))
              (cs (vector-ref c-slots i)))
         (cond
           ;; parkSlot
           ((fx> c-parked p-parked)
            (let-values (((st _w) (bs-slot-park! tbl i (+ 1000 i) (slot-ep cs) 0 0 0 +dummy-root32+)))
              (unless (fx= st +bs-st-ok+)
                (displayln "CONFORMANCE_PARK_REJECTED step=" step-idx " slot=" i " st=" st)
                (exit 1))))
           ;; markDirty
           ((and (fx= (slot-st ps) (slot-st cs)) (fx= (slot-dirty ps) 0) (fx= (slot-dirty cs) 1))
            (let ((st (bs-slot-mark-dirty! tbl i)))
              (unless (fx= st +bs-st-ok+)
                (displayln "CONFORMANCE_MARK_DIRTY_REJECTED step=" step-idx " slot=" i " st=" st)
                (exit 1))))
           ;; tryLocalResume
           ((fx> c-resume p-resume)
            (let-values (((st _w) (bs-slot-try-local-resume! tbl i (slot-ep cs))))
              (unless (fx= st +bs-st-ok+)
                (displayln "CONFORMANCE_RESUME_REJECTED step=" step-idx " slot=" i " st=" st)
                (exit 1))))
           ;; trySteal
           ((fx> c-steal p-steal)
            (let-values (((st _w _b _pk _mc _bc _r) (bs-slot-try-steal! tbl i (slot-ep cs) (slot-dl cs))))
              (unless (fx= st +bs-st-ok+)
                (displayln "CONFORMANCE_STEAL_REJECTED step=" step-idx " slot=" i " st=" st)
                (exit 1))))
           ;; acceptRemoteResult
           ((and (fx> c-res p-res) (fx= (slot-st ps) +bs-state-stolen-remote+))
            (let-values (((st _w) (bs-slot-accept-result! tbl i (slot-gen ps) (slot-ep ps) (slot-ep ps) (slot-rval cs) 77)))
              (unless (fx= st +bs-st-ok+)
                (displayln "CONFORMANCE_ACCEPT_RESULT_REJECTED step=" step-idx " slot=" i " st=" st)
                (exit 1))))
           ;; completeLocal
           ((and (fx> c-res p-res) (fx= (slot-st ps) +bs-state-running-local+))
            (let-values (((st _w) (bs-slot-complete-local! tbl i (slot-gen ps) (slot-ep ps) (slot-ep ps) (slot-rval cs) 77)))
              (unless (fx= st +bs-st-ok+)
                (displayln "CONFORMANCE_COMPLETE_LOCAL_REJECTED step=" step-idx " slot=" i " st=" st)
                (exit 1))))
           ;; cancelRace
           ((fx= (slot-st cs) +bs-state-aborted+)
            (let ((st (bs-slot-cancel-race! tbl i (+ (slot-ep ps) 1))))
              (unless (fx= st +bs-st-ok+)
                (displayln "CONFORMANCE_CANCEL_RACE_REJECTED step=" step-idx " slot=" i " st=" st)
                (exit 1))))
           (else
            (displayln "CONFORMANCE_UNCLASSIFIED_SLOT_STEP step=" step-idx " slot=" i)
            (exit 1)))))
      ;; 6. No-op step (rejected invalid action in Quint): verify overflow firewalls too
      ((null? changed)
       (probe-overflow-firewalls! step-idx tbl))
      (else
       (displayln "CONFORMANCE_MULTI_SLOT_UNCLASSIFIED step=" step-idx " changed=" changed)
       (exit 1)))))

(def (replay-trace! path)
  (let* ((doc    (call-with-input-file path read-json))
         (states (jref doc "states" '()))
         (tbl    (bs-table-create +num-slots+)))
    (when (or (not tbl) (null? states))
      (displayln "CONFORMANCE_INIT_FAILED path=" path)
      (exit 1))
    (assert-table-match! 0 (car states) tbl)
    (let lp ((idx 1) (prev (car states)) (rest (cdr states)))
      (unless (null? rest)
        (replay-step! idx prev (car rest) tbl)
        (assert-table-match! idx (car rest) tbl)
        (lp (fx+ idx 1) (car rest) (cdr rest))))
    (unless (bs-table-destroyed? tbl)
      (bs-table-destroy! tbl))
    ;; Deterministic live u64 positive + overflow firewall probe (independent of trace seed).
    (let ((ptbl (bs-table-create 2)))
      (unwind-protect
        (begin
          (let-values (((st-ok _w1) (bs-slot-park! ptbl 0 1 1 0 0 0 +dummy-root32+)))
            (unless (fx= st-ok +bs-st-ok+)
              (displayln "CONFORMANCE_LIVE_PARK_FAILED st=" st-ok)
              (exit 1)))
          (let-values (((st-ov _w2) (bs-slot-park! ptbl 1 (+ #xFFFFFFFFFFFFFFFF 1) 1 0 0 0 +dummy-root32+)))
            (unless (fx= st-ov +bs-st-not-found+)
              (displayln "CONFORMANCE_U64_OVERFLOW_ACCEPTED st=" st-ov)
              (exit 1))))
        (bs-table-destroy! ptbl)))
    (unless (and (engine-contract-admissible? BranchStealTableEngine. '((n-slots . 4)))
                 (not (engine-contract-admissible? BranchStealTableEngine.
                        '((n-slots . 65537)))))
      (displayln "CONFORMANCE_BS_CONTRACT_ADMISSIBILITY_FAILED")
      (exit 1))
    (displayln "BRANCH_STEAL_ITF_CONFORMANCE_OK steps=" (length states))))

(def (main . args)
  (when (null? args)
    (displayln "usage: branch-steal-itf-conformance.ss <trace.itf.json>")
    (exit 2))
  (replay-trace! (car args)))
