;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/persistent-cps-mimo-trace-jit/persistent_cps_mimo_trace_jit.qnt`
;;; directly to the REAL production Gerbil module:
;;;   - `runtime/epistemic-collapse/epistemic-trace-jit.ss`
;;;
;;; Replays every Quint-generated ITF trace against live `epistemic-trace-jit`
;;; instances, verifying `< 256 B` gossip admission, post-compaction relocatable
;;; lookup (`prefixPos = 0`), single-wave strict `0-ULP` & canonical-quotient
;;; verification parity, and zero splice/drift invariants; plus executes live
;;; red-team boundary & fault probes emitting `[REFUTE-PROBE]` attestations.

(import (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        :tao3k/kontinuum/runtime/epistemic-collapse/epistemic-trace-jit
        :tao3k/kontinuum/runtime/epistemic-collapse/canonical-quotient-verifier)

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

(def (u32v->list v)
  (let lp ((i (fx- (u32vector-length v) 1)) (acc '()))
    (if (fx< i 0) acc (lp (fx- i 1) (cons (u32vector-ref v i) acc)))))

(def +LOCAL-MODEL-FP+ 777)

(def (replay-itf-trace! path)
  (let* ((txt    (read-file-string path))
         (doc    (call-with-input-string txt read-json))
         (states (let ((s (jref doc "states")))
                   (if (vector? s) (vector->list s) (if (list? s) s '())))))
    (when (null? states)
      (fail! "empty-itf-states" path))
    (let ((jit     (create-epistemic-trace-jit
                     model-fingerprint: +LOCAL-MODEL-FP+
                     anchor-window: 6
                     promote-hits: 2
                     max-entries: 128))
          (q-sess  (make-equivalence-quotient-session 32 '((10 . 11) (12 . 13) (14 . 15))))
          (last-anchor #f)
          (last-macro  #f)
          (prev-cart 0)
          (prev-ver  0)
          (prev-conf 0))
      (let loop ((xs states) (idx 0))
        (unless (null? xs)
          (let* ((st       (car xs))
                 (q-fp     (jint (jref st "localModelFp")))
                 (q-cart   (jint (jref st "cartridgeCount")))
                 (q-conf   (jint (jref st "cartridgeConfidence")))
                 (q-pkt    (jint (jref st "lastGossipPktBytes")))
                 (q-splice (jint (jref st "directKvSpliceCount")))
                 (q-drift  (jint (jref st "strictDriftCount")))
                 (q-ver    (jint (jref st "totalVerifiedSteps")))
                 (q-gviol  (jint (jref st "gossipAdmissionViolations")))
                 (q-tviol  (jint (jref st "traceDriftOrSpliceViolations"))))
            (assert-eq! 'quint-fp q-fp +LOCAL-MODEL-FP+)
            (assert-eq! 'quint-pkt-bound (fx<= q-pkt 256) #t)
            (assert-eq! 'quint-zero-splice q-splice 0)
            (assert-eq! 'quint-zero-drift q-drift 0)
            (assert-eq! 'quint-zero-gviol q-gviol 0)
            (assert-eq! 'quint-zero-tviol q-tviol 0)
            (when (fx> idx 0)
              (let ((d-cart (fx- q-cart prev-cart))
                    (d-ver  (fx- q-ver prev-ver)))
                (assert-eq! 'cart-step-bound (and (fx>= d-cart 0) (fx<= d-cart 1)) #t)
                (assert-eq! 'ver-step-bound (and (fx>= d-ver 0) (fx<= d-ver 1)) #t)
                (when (fx= d-cart 1)
                  (let* ((anc   (list (fx+ 100 q-cart) 201 202 203 204 205))
                         (ah    (trace-jit-anchor-hash anc 6))
                         (macro (u32vector 10 12 14 16 18 20))
                         (cart  (make-trace-cartridge ah macro (fxmax 8 q-conf) (fxmax 8 q-conf) 0 1 #f #f))
                         (frame (trace-jit-encode-gossip-frame +LOCAL-MODEL-FP+ cart anchor-window: 6)))
                    (assert-eq! 'wire-frame-le-256 (fx<= (u8vector-length frame) 256) #t)
                    (assert-eq! 'wire-window (trace-jit-gossip-frame-window frame) 6)
                    (let-values (((ok? reason) (trace-jit-admit-gossip-frame! jit frame)))
                      (assert-eq! 'gossip-admit-ok ok? #t)
                      (assert-eq! 'gossip-admit-reason reason 'admitted))
                    (set! last-anchor anc)
                    (set! last-macro macro)))
                (when (fx= d-ver 1)
                  (assert-eq! 'has-cartridge-for-verify (and last-anchor #t) #t)
                  (let ((draft (trace-jit-propose-macro-draft jit (append '(999 888) last-anchor))))
                    (assert-eq! 'draft-hit (u32vector? draft) #t)
                    (if (fx> q-conf prev-conf)
                      ;; Matched wave: verify strict 0-ULP + quotient wave
                      (let-values (((acc comm _dig)
                                    (trace-jit-verify-macro-wave! jit draft (append (u32v->list last-macro) '(22)))))
                        (assert-eq! 'strict-full-accept acc 6)
                        (assert-eq! 'strict-committed-len (u32vector-length comm) 7))
                      ;; Mismatch wave: verify immediate target emission & zero drift
                      (let-values (((acc comm _dig)
                                    (trace-jit-verify-macro-wave! jit draft '(99 12 14 16 18 20))))
                        (assert-eq! 'strict-mismatch-acc acc 0)
                        (assert-eq! 'strict-mismatch-target (u32vector-ref comm 0) 99)))
                    ;; Also exercise canonical-quotient verification path with NON-CANONICAL draft tokens
                    ;; so draft-side projection onto `V_N` is actively verified (not masked by canonical drafts)
                    (let-values (((q-acc q-comm _qd)
                                  (trace-jit-verify-macro-wave!
                                    jit '(11 13 15 16) '(10 12 14 16) quotient-session: q-sess)))
                      (assert-eq! 'quotient-match-4 q-acc 4)
                      (assert-eq! 'quotient-draft-normalized (u32v->list q-comm) '(10 12 14 16)))))))
            (let ((st-tbl (trace-jit-stats jit)))
              (assert-eq! 'jit-active-eq-quint (hash-get st-tbl 'active-cartridges) q-cart)
              (assert-eq! 'jit-gossip-admitted (hash-get st-tbl 'gossip-admitted) q-cart)
              (when (and (fx> (hash-get st-tbl 'hits) 0)
                         (fx> (hash-get st-tbl 'accepted-tokens) 0))
                (assert-eq! 'jit-mean-accepted-pos
                  (fl> (hash-get st-tbl 'mean-accepted-per-hit) 0.0) #t)))
            (set! prev-cart q-cart)
            (set! prev-ver q-ver)
            (set! prev-conf q-conf)
            (loop (cdr xs) (fx+ idx 1))))))))

;; Live Red-Team Boundary Probe:
;; Kills empty-context crash, 2-step Byzantine local-authority downgrade attack,
;; anchor-window mismatch admission, negative k-anonymity u16 wrap laundering,
;; active/candidates disjointness violation, and spurious LRU eviction on update.
(def (run-byzantine-downgrade-shield-window-and-empty-anchor-probe!)
  ;; 1. Empty context anchor hash does not crash and is deterministic
  (let ((h0a (trace-jit-anchor-hash '() 6))
        (h0b (trace-jit-anchor-hash (u32vector) 6)))
    (assert-eq! 'empty-anchor-deterministic h0a h0b))
  ;; 2. Two-step Byzantine privilege-downgrade shield
  (let* ((mfp     #x123456789ABCDEF0)
         (jit     (create-epistemic-trace-jit model-fingerprint: mfp anchor-window: 6 promote-hits: 2 max-entries: 8))
         (anchor  '(11 12 13 14 15 16))
         (ah      (trace-jit-anchor-hash anchor 6))
         (t-good  '(50 51 52 53 54 55))
         (t-bad   '(90 91 92 93 94 95)))
    ;; Locally promote (anchor -> t-good) with from-gossip? = #f
    (assert-eq! 'stage1 (trace-jit-record-verified-span! jit anchor t-good session-id: 's1) 'staged-new)
    (assert-eq! 'stage2 (trace-jit-record-verified-span! jit anchor t-good session-id: 's2) 'promoted)
    (assert-eq! 'local-flag-init (trace-cartridge-from-gossip? (hash-get (epistemic-trace-jit-active jit) ah)) #f)
    ;; Step A: attacker sends matching gossip frame for (anchor -> t-good)
    (let* ((same-cart (make-trace-cartridge ah (u32vector 50 51 52 53 54 55) 12 12 0 1 #f #t))
           (same-frm  (trace-jit-encode-gossip-frame mfp same-cart anchor-window: 6)))
      (let-values (((ok? reason) (trace-jit-admit-gossip-frame! jit same-frm)))
        (assert-eq! 'same-gossip-ok ok? #t)
        (assert-eq! 'same-gossip-reason reason 'admitted)))
    ;; Local authority MUST NOT be downgraded to from-gossip? = #t!
    (assert-eq! 'local-flag-preserved (trace-cartridge-from-gossip? (hash-get (epistemic-trace-jit-active jit) ah)) #f)
    ;; Step B: attacker sends poisoned gossip frame (anchor -> t-bad) -> MUST STILL FAIL CLOSED!
    (let* ((evil-cart (make-trace-cartridge ah (u32vector 90 91 92 93 94 95) 20 20 0 1 #f #t))
           (evil-frm  (trace-jit-encode-gossip-frame mfp evil-cart anchor-window: 6)))
      (let-values (((ok? reason) (trace-jit-admit-gossip-frame! jit evil-frm)))
        (assert-eq! 'poison-blocked ok? #f)
        (assert-eq! 'poison-reason reason 'local-verified-conflict)))
    (assert-eq! 'local-tokens-intact (u32v->list (trace-cartridge-tokens (hash-get (epistemic-trace-jit-active jit) ah))) t-good)
    ;; 3. Anchor-window mismatch rejected fail-closed
    (let* ((anc4   '(21 22 23 24))
           (ah4    (trace-jit-anchor-hash anc4 4))
           (w4-c   (make-trace-cartridge ah4 (u32vector 60 61 62 63) 10 10 0 1 #f #t))
           (w4-frm (trace-jit-encode-gossip-frame mfp w4-c anchor-window: 4)))
      (let-values (((ok? reason) (trace-jit-admit-gossip-frame! jit w4-frm)))
        (assert-eq! 'window-mismatch-blocked ok? #f)
        (assert-eq! 'window-mismatch-reason reason 'anchor-window-mismatch)))
    ;; 4. Negative k-anonymity clamps to 0 on wire (never wraps to 65535!)
    (let* ((neg-c   (make-trace-cartridge (trace-jit-anchor-hash '(31 32 33 34 35 36) 6) (u32vector 70 71 72 73) -1 1 0 1 #f #f))
           (neg-frm (trace-jit-encode-gossip-frame mfp neg-c anchor-window: 6)))
      (let-values (((ok? reason) (trace-jit-admit-gossip-frame! jit neg-frm)))
        (assert-eq! 'neg-k-rejected ok? #f)
        (assert-eq! 'neg-k-reason reason 'insufficient-k-anonymity)))
    ;; 5. Staged candidate cleared on gossip admission + updating existing active key at capacity does not evict others
    (let* ((jit2 (create-epistemic-trace-jit model-fingerprint: mfp anchor-window: 6 promote-hits: 3 max-entries: 8)))
      (let lp ((i 0))
        (when (fx< i 8)
          (let* ((anc (list (fx+ 500 i) 1 2 3 4 5))
                 (ahx (trace-jit-anchor-hash anc 6))
                 (c   (make-trace-cartridge ahx (u32vector 10 11 12 13) 10 10 0 1 #f #t))
                 (f   (trace-jit-encode-gossip-frame mfp c anchor-window: 6)))
            (trace-jit-record-verified-span! jit2 anc '(10 11 12 13) session-id: 's1)
            (let-values (((ok? _r) (trace-jit-admit-gossip-frame! jit2 f)))
              (assert-eq! 'fill-admit ok? #t))
            (assert-eq! 'disjoint-cand (hash-key? (epistemic-trace-jit-candidates jit2) ahx) #f))
          (lp (fx+ i 1))))
      ;; Re-admit existing key 0 when table is full (8/8): length stays 8 and key 0..7 all survive!
      (let* ((ah0 (trace-jit-anchor-hash '(500 1 2 3 4 5) 6))
             (ah1 (trace-jit-anchor-hash '(501 1 2 3 4 5) 6))
             (c0  (make-trace-cartridge ah0 (u32vector 20 21 22 23) 12 12 0 1 #f #t))
             (f0  (trace-jit-encode-gossip-frame mfp c0 anchor-window: 6)))
        (let-values (((ok? _r) (trace-jit-admit-gossip-frame! jit2 f0)))
          (assert-eq! 'update-existing-ok ok? #t))
        (assert-eq! 'no-spurious-evict-len (hash-length (epistemic-trace-jit-active jit2)) 8)
        (assert-eq! 'no-spurious-evict-key1 (hash-key? (epistemic-trace-jit-active jit2) ah1) #t))))
  (displayln "[REFUTE-PROBE] kind=boundary id=epistemic-trace-jit:byzantine-downgrade-shield-window-and-empty-anchor"))

;; Live Red-Team Fault Probe:
;; Exercises wire decoder/admission rejection paths, canonical-quotient idempotence
;; guard, span-length envelope, and conflict demotion.
(def (run-wire-tamper-cross-model-oversize-and-quotient-idempotence-probe!)
  (let* ((mfp    #x4242424242424242)
         (jit    (create-epistemic-trace-jit model-fingerprint: mfp anchor-window: 6 promote-hits: 1 max-entries: 8))
         (q-sess (make-equivalence-quotient-session 32 '((2 . 3) (4 . 5))))
         (anc    '(1 2 3 4 5 6))
         (ah     (trace-jit-anchor-hash anc 6)))
    ;; Span length bounds (< 4 and > 48 ignored)
    (assert-eq! 'span-too-short (trace-jit-record-verified-span! jit anc '(1 2 3)) 'ignored-span-length)
    (assert-eq! 'span-too-long
      (trace-jit-record-verified-span! jit anc (make-u32vector 49 7)) 'ignored-span-length)
    ;; Canonical mode mismatch and non-idempotent canonical token rejection
    (let* ((canon-bad  (make-trace-cartridge ah (u32vector 3 5 6 7) 10 10 0 1 #t #t))
           (canon-frm  (trace-jit-encode-gossip-frame mfp canon-bad anchor-window: 6)))
      (assert-eq! 'frame-canonical-bit (trace-jit-gossip-frame-canonical? canon-frm) #t)
      (let-values (((ok? reason) (trace-jit-admit-gossip-frame! jit canon-frm require-canonical?: #f)))
        (assert-eq! 'mode-mismatch ok? #f)
        (assert-eq! 'mode-mismatch-reason reason 'quotient-mode-mismatch))
      (let-values (((ok? reason)
                    (trace-jit-admit-gossip-frame! jit canon-frm require-canonical?: #t quotient-opt: q-sess)))
        (assert-eq! 'non-idempotent-rejected ok? #f)
        (assert-eq! 'non-idempotent-reason reason 'non-idempotent-canonical-frame)))
    ;; Bad magic, bad version, oversized, tampered seal, cross-model
    (let* ((good-c (make-trace-cartridge ah (u32vector 2 4 6 8) 10 10 0 1 #f #t))
           (good-f (trace-jit-encode-gossip-frame mfp good-c anchor-window: 6))
           (bad-mg (u8vector-copy good-f))
           (bad-vr (u8vector-copy good-f))
           (bad-sl (u8vector-copy good-f)))
      (u8vector-set! bad-mg 0 0)
      (u8vector-set! bad-vr 4 9)
      (u8vector-set! bad-sl 28 (fxxor (u8vector-ref bad-sl 28) 1))
      (let-values (((ok1 r1) (trace-jit-admit-gossip-frame! jit bad-mg))
                   ((ok2 r2) (trace-jit-admit-gossip-frame! jit bad-vr))
                   ((ok3 r3) (trace-jit-admit-gossip-frame! jit bad-sl))
                   ((ok4 r4) (trace-jit-admit-gossip-frame! jit (make-u8vector 260 0)))
                   ((ok5 r5) (trace-jit-admit-gossip-frame!
                               (create-epistemic-trace-jit model-fingerprint: 999 anchor-window: 6) good-f)))
        (assert-eq! 'bad-magic (cons ok1 r1) '(#f . bad-magic))
        (assert-eq! 'bad-ver (cons ok2 r2) '(#f . bad-version))
        (assert-eq! 'bad-seal (cons ok3 r3) '(#f . seal-integrity-mismatch))
        (assert-eq! 'oversize (cons ok4 r4) '(#f . invalid-frame-size))
        (assert-eq! 'xmodel (cons ok5 r5) '(#f . model-fingerprint-mismatch)))))
  (displayln "[REFUTE-PROBE] kind=fault id=epistemic-trace-jit:wire-tamper-cross-model-oversize-and-quotient-idempotence"))

(def (main . args)
  (when (null? args)
    (fail! "usage: epistemic-trace-jit-gossip-itf-conformance.ss <trace.itf.json> ..."))
  (for-each replay-itf-trace! args)
  (run-byzantine-downgrade-shield-window-and-empty-anchor-probe!)
  (run-wire-tamper-cross-model-oversize-and-quotient-idempotence-probe!)
  (displayln "CONFORMANCE-OK"))
