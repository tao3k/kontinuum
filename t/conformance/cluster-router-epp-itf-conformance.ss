;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/cluster_router_epp_sync_lifecycle_spec.qnt` directly to
;;; REAL production Gerbil modules:
;;;   - `server/http-plane/features/cluster-gateway/cluster-router-epp-state.ss`
;;;   - `server/http-plane/features/cluster-gateway/cluster-router-epp-scoring.ss`
;;;
;;; Replays every Quint-generated ITF trace against a live `cluster-router-epp`
;;; instance (`owner-capacity: 4`, 3 backends), asserts exact state equality
;;; across CAS lifecycle epochs, atomic request/RR counters, tear-free policy
;;; snapshots, bounded FIFO owner-map counts & evictions, and fail-closed
;;; constant-time admin auth; plus executes live boundary & multi-thread CAS
;;; red-team probes emitting structured `[REFUTE-PROBE]` attestations.

(import (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        :std/sync/atomic
        (only-in :clan/poo/object .@ .ref)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-epp-scoring
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-epp-state)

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

(def (fail! msg . args)
  (display "CONFORMANCE-FAIL: ")
  (display msg)
  (for-each (lambda (a) (display " ") (write a)) args)
  (newline)
  (exit 1))

(def (assert-eq! label actual expected)
  (unless (equal? actual expected)
    (fail! label 'actual actual 'expected expected)))

(def (run-admin-fail-closed-check!)
  (let ((r-empty (make-cluster-router-epp backends: '("http://127.0.0.1:19591") admin-token: ""))
        (r-none  (make-cluster-router-epp backends: '("http://127.0.0.1:19591") admin-token: #f))
        (r-auth  (make-cluster-router-epp backends: '("http://127.0.0.1:19591") admin-token: "secret-epp-token")))
    (assert-eq! 'admin-empty-cfg (cluster-router-admin-authorized? r-empty "") #f)
    (assert-eq! 'admin-none-cfg  (cluster-router-admin-authorized? r-none "secret-epp-token") #f)
    (assert-eq! 'admin-wrong-tok (cluster-router-admin-authorized? r-auth "secret-epp-tokeN") #f)
    (assert-eq! 'admin-empty-tok (cluster-router-admin-authorized? r-auth "") #f)
    (assert-eq! 'admin-good-tok  (cluster-router-admin-authorized? r-auth "secret-epp-token") #t)))

(def (replay-itf-trace! path)
  (let* ((txt    (read-file-string path))
         (doc    (call-with-input-string txt read-json))
         (states (let ((s (jref doc "states")))
                   (if (vector? s) (vector->list s) (if (list? s) s '())))))
    (when (null? states)
      (fail! "empty-itf-states" path))
    (let* ((r (make-cluster-router-epp
                backends: '("http://127.0.0.1:19591" "http://127.0.0.1:19592" "http://127.0.0.1:19593")
                admin-token: "epp-secret"
                owner-capacity: 4))
           (live-keys '())
           (next-key-seq 0)
           (prev-lc 0)
           (prev-reqs 0)
           (prev-pver 1)
           (prev-ocnt 0)
           (prev-oevic 0))
      (let loop ((xs states) (idx 0))
        (unless (null? xs)
          (let* ((st      (car xs))
                 (q-lc    (jint (jref st "lifecycle")))
                 (q-se    (jint (jref st "startEpochs")))
                 (q-sh    (jint (jref st "stopHooksFired")))
                 (q-pid   (jint (jref st "policyId")))
                 (q-pver  (jint (jref st "policyVersion")))
                 (q-ocnt  (jint (jref st "ownerCount")))
                 (q-oevic (jint (jref st "ownerEvictions")))
                 (q-rr    (jint (jref st "rrCursor")))
                 (q-reqs  (jint (jref st "atomicRequests")))
                 (q-byp   (jint (jref st "adminAuthBypassCount"))))
            (when (fx> idx 0)
              ;; 1. Exact-once CAS lifecycle transitions
              (cond
               ((and (fx= prev-lc 0) (fx= q-lc 1))
                (assert-eq! 'cas-begin-start (cluster-router-try-begin-start! r) #t))
               ((and (fx= prev-lc 1) (fx= q-lc 2))
                (assert-eq! 'cas-finish-start (cluster-router-finish-start! r) #t))
               ((and (fx= prev-lc 1) (fx= q-lc 0))
                (assert-eq! 'cas-abort-start (cluster-router-abort-start! r) #t))
               ((and (fx= prev-lc 2) (fx= q-lc 3))
                (assert-eq! 'cas-begin-stop (cluster-router-try-begin-stop! r) #t))
               ((and (fx= prev-lc 3) (fx= q-lc 0))
                (assert-eq! 'cas-finish-stop (cluster-router-finish-stop! r) #t))
               ((fx= prev-lc q-lc)
                ;; Verify duplicate start / duplicate stop fail closed on real CAS
                (when (not (fx= q-lc 0))
                  (assert-eq! 'cas-reject-dup-start (cluster-router-try-begin-start! r) #f))
                (when (not (fx= q-lc 2))
                  (assert-eq! 'cas-reject-dup-stop (cluster-router-try-begin-stop! r) #f))))
              ;; 2. Atomic request counter + wait-free CAS RR cursor
              (when (fx> q-reqs prev-reqs)
                (cluster-router-bump-counter! r 'requests-atomic 1)
                (cluster-router-next-rr-cursor! r))
              ;; 3. Tear-free policy reload
              (when (fx> q-pver prev-pver)
                (let* ((pid-str (string-append "policy-" (number->string q-pid)))
                       (res     (cluster-router-reload-policy!
                                  r datum: (list->hash-table `(("policy-id" . ,pid-str))))))
                  (assert-eq! 'policy-reload-ok (cdr (assoc 'ok res)) #t)
                  (let-values (((pol ver) (cluster-router-policy-snapshot r)))
                    (assert-eq! 'policy-snap-id (.ref pol 'policy-id) pid-str)
                    (assert-eq! 'policy-snap-ver ver q-pver))))
              ;; 4. Bounded FIFO owner-map record & forget
              (cond
               ((or (fx> q-ocnt prev-ocnt) (fx> q-oevic prev-oevic))
                (let ((k (string-append "resp-" (number->string next-key-seq))))
                  (set! next-key-seq (fx+ next-key-seq 1))
                  (cluster-router-record-owner! r "tenant-itf" k (modulo next-key-seq 3))
                  (set! live-keys (append live-keys (list k)))
                  (when (fx> (length live-keys) 4)
                    (set! live-keys (cdr live-keys)))))
               ((fx< q-ocnt prev-ocnt)
                (when (pair? live-keys)
                  (let ((k (car live-keys)))
                    (set! live-keys (cdr live-keys))
                    (cluster-router-forget-owner! r "tenant-itf" k))))))
            ;; Differential state checks at every trace step
            (assert-eq! 'lifecycle-state (cluster-router-lifecycle-state r) q-lc)
            (assert-eq! 'start-epochs    (cluster-router-counter-ref r 'start-epochs-atomic) q-se)
            (assert-eq! 'stop-hooks      (cluster-router-counter-ref r 'stop-hooks-atomic) q-sh)
            (assert-eq! 'requests-atomic (cluster-router-counter-ref r 'requests-atomic) q-reqs)
            (assert-eq! 'rr-cursor       (cluster-router-peek-rr-cursor r) q-rr)
            (assert-eq! 'owner-count     (cluster-router-owner-count r) q-ocnt)
            (assert-eq! 'owner-evictions (cluster-router-counter-ref r 'owner-evictions-atomic) q-oevic)
            (assert-eq! 'admin-bypass-0  q-byp 0)
            (let-values (((_pol ver) (cluster-router-policy-snapshot r)))
              (assert-eq! 'policy-version ver q-pver))
            (set! prev-lc q-lc)
            (set! prev-reqs q-reqs)
            (set! prev-pver q-pver)
            (set! prev-ocnt q-ocnt)
            (set! prev-oevic q-oevic))
          (loop (cdr xs) (fx+ idx 1)))))))

;; Live Red-Team Boundary Probe:
;; 1. Cross-tenant delimiter-injection keys ("foo","bar::baz") vs ("foo::bar","baz")
;; 2. FIFO order preservation across forget + re-insert (stale tombstone immunity)
;; 3. Bounded owner-fifo-box compaction under 400 record/forget churn cycles
(def (run-owner-fifo-and-tenant-boundary-probe!)
  (let ((ka (cluster-router-owner-key "foo" "bar::baz"))
        (kb (cluster-router-owner-key "foo::bar" "baz")))
    (when (string=? ka kb)
      (fail! "cross-tenant-owner-key-collision" ka kb)))
  (let ((r (make-cluster-router-epp backends: '("http://127.0.0.1:19591" "http://127.0.0.1:19592")
                                    owner-capacity: 2)))
    (cluster-router-record-owner! r "t" "k1" 0)
    (cluster-router-record-owner! r "t" "k2" 1)
    (cluster-router-forget-owner! r "t" "k1")
    (cluster-router-record-owner! r "t" "k1" 0)
    (cluster-router-record-owner! r "t" "k3" 1)
    (assert-eq! 'reinsert-k1-survives (cluster-router-lookup-owner r "t" "k1") 0)
    (assert-eq! 'oldest-k2-evicted    (cluster-router-lookup-owner r "t" "k2") #f)
    (assert-eq! 'newest-k3-present    (cluster-router-lookup-owner r "t" "k3") 1)
    ;; Tail-reversal pop during eviction must preserve exact non-zero queue length (not clamp to 0)
    (assert-eq! 'evict-tail-pop-len   (atomic-box-ref (.@ r owner-fifo-len-box)) 2)
    ;; Policy reload with non-empty path must take precedence over datum (not fall through to datum branch)
    (let ((empty-res (cluster-router-reload-policy! r path: "" datum: (make-hash-table)))
          (path-res  (cluster-router-reload-policy! r path: "nonexistent-router-policy.json" datum: (make-hash-table))))
      (assert-eq! 'empty-path-uses-datum   (cdr (assq 'ok empty-res)) #t)
      (assert-eq! 'nonempty-path-precedes  (cdr (assq 'ok path-res)) #f)))
  (let ((r (make-cluster-router-epp backends: '("http://127.0.0.1:19591") owner-capacity: 2)))
    (let lp ((i 0))
      (when (fx< i 400)
        (let ((k (string-append "churn-" (number->string i))))
          (cluster-router-record-owner! r "t" k 0)
          (cluster-router-forget-owner! r "t" k))
        (lp (fx+ i 1))))
    (let* ((q    (atomic-box-ref (.@ r owner-fifo-box)))
           (qlen (fx+ (length (car q)) (length (cdr q)))))
      (assert-eq! 'churn-live-zero (cluster-router-owner-count r) 0)
      (unless (fx<= qlen 4)
        (fail! "owner-fifo-tombstone-leak" qlen))))
  ;; 4. Verify lazy O(1) tombstone buffering (<= 2*cap) AND compaction once > 2*cap
  (let ((r (make-cluster-router-epp backends: '("http://127.0.0.1:19591") owner-capacity: 2)))
    (cluster-router-record-owner! r "t" "k1" 0)
    (cluster-router-record-owner! r "t" "k2" 0)
    (cluster-router-forget-owner! r "t" "k1")
    (cluster-router-record-owner! r "t" "k1" 0)
    ;; 2 live + 1 tombstone = 3 <= 2*cap(4): must NOT prematurely compact on every write
    (assert-eq! 'fifo-lazy-len (atomic-box-ref (.@ r owner-fifo-len-box)) 3)
    (cluster-router-forget-owner! r "t" "k1")
    (cluster-router-record-owner! r "t" "k1" 0)
    (cluster-router-forget-owner! r "t" "k1")
    (cluster-router-record-owner! r "t" "k1" 0)
    ;; 5 > 2*cap(4): must compact tombstones back down to 2 live entries
    (assert-eq! 'fifo-compacted-len (atomic-box-ref (.@ r owner-fifo-len-box)) 2)
    ;; 5. Floor-at-zero CAS handler leave & tear-free health snapshot consistency
    (assert-eq! 'leave-floor-zero-empty (cluster-router-leave-handler! r) 0)
    (cluster-router-enter-handler! r)
    (cluster-router-enter-handler! r)
    (assert-eq! 'leave-2-to-1 (cluster-router-leave-handler! r) 1)
    (assert-eq! 'leave-1-to-0 (cluster-router-leave-handler! r) 0)
    (assert-eq! 'leave-floor-0 (cluster-router-leave-handler! r) 0)
    (assert-eq! 'active-handlers-nonneg (cluster-router-counter-ref r 'active-handlers-atomic) 0)
    (cluster-router-update-health-snapshot!
      r (list '((healthy . #t) (sleeping . #f)) '((healthy . #f) (sleeping . #t))))
    (let ((st (cluster-router-stats-alist r)))
      (assert-eq! 'stats-healthy  (cdr (assq 'healthy-backends st)) 1)
      (assert-eq! 'stats-sleeping (cdr (assq 'sleeping-backends st)) 1)))
  (displayln "[REFUTE-PROBE] kind=boundary id=cluster-router-epp:owner-fifo-reinsert-and-bounded-compaction"))

;; Live Red-Team Concurrency Probe:
;; 4 concurrent threads racing exact-once CAS start/stop over 32 epochs.
(def (run-cas-exact-once-race-probe!)
  (let ((r (make-cluster-router-epp backends: '("http://127.0.0.1:19591" "http://127.0.0.1:19592"))))
    (let ep-lp ((epoch 0))
      (when (fx< epoch 32)
        (let* ((wins (make-atomic-fxbox 0))
               (ths  (map (lambda (_i)
                            (make-thread
                              (lambda ()
                                (when (cluster-router-try-begin-start! r)
                                  (atomic-fxbox-fetch-add! wins 1 (memory-order sequentially-consistent))))))
                          '(0 1 2 3))))
          (for-each thread-start! ths)
          (for-each thread-join! ths)
          (assert-eq! 'race-start-single-winner (atomic-fxbox-ref wins (memory-order acquire)) 1)
          (assert-eq! 'race-finish-start (cluster-router-finish-start! r) #t))
        (let* ((swins (make-atomic-fxbox 0))
               (sths  (map (lambda (_i)
                             (make-thread
                               (lambda ()
                                 (when (cluster-router-try-begin-stop! r)
                                   (atomic-fxbox-fetch-add! swins 1 (memory-order sequentially-consistent))))))
                           '(0 1 2 3))))
          (for-each thread-start! sths)
          (for-each thread-join! sths)
          (assert-eq! 'race-stop-single-winner (atomic-fxbox-ref swins (memory-order acquire)) 1)
          (assert-eq! 'race-finish-stop (cluster-router-finish-stop! r) #t))
        (ep-lp (fx+ epoch 1))))
    (assert-eq! 'race-total-starts (cluster-router-counter-ref r 'start-epochs-atomic) 32)
    (assert-eq! 'race-total-stops  (cluster-router-counter-ref r 'stop-hooks-atomic) 32)
    (assert-eq! 'race-final-stopped (cluster-router-lifecycle-state r) +router-lifecycle-stopped+))
  (displayln "[REFUTE-PROBE] kind=concurrency id=cluster-router-epp:cas-exact-once-start-stop-race"))

(def (main . args)
  (when (null? args)
    (fail! "usage: cluster-router-epp-itf-conformance.ss <trace.itf.json>"))
  (run-admin-fail-closed-check!)
  (replay-itf-trace! (car args))
  (run-owner-fifo-and-tenant-boundary-probe!)
  (run-cas-exact-once-race-probe!)
  (displayln "CONFORMANCE-OK cluster-router-epp-lifecycle"))
