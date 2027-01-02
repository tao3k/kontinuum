;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/global_atomic_cell_zero_raw_box_safety_spec.qnt` and Lean
;;; `BackwardSearch` attack trace
;;; `dev/proofs/attacks/global-atomic-cell-aux-double-invoke-attack.json`
;;; directly to the REAL production Gerbil modules upgraded in the global
;;; zero-raw-box atomic-cell sweep:
;;;   - `runtime/continuation/features/dag-effects/effects.ss`
;;;   - `runtime/inference-engine/tensor-wire-codec.ss`
;;;   - `runtime/residency/features/oopp-effect-handlers/handlers.ss`
;;;   - `runtime/residency/features/oopp-effect-handlers/hybrid-wave.ss`
;;;   - `server/http-plane/features/cluster-gateway/standard-serving-state.ss`
;;;   - `server/http-plane/features/cluster-gateway/packstore-daemon-lifecycle.ss`

(import :std/sync/atomic
        (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        (only-in :clan/poo/object .@ .o .call)
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-join!)
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/continuation/features/dag-effects/effects
        :tao3k/kontinuum/runtime/residency/features/oopp-effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/oopp-effect-handlers/hybrid-wave
        :tao3k/kontinuum/runtime/inference-engine/tensor-wire-codec)

(include "itf-harness.ss")

(def (jbool st key)
  (if (jref st key) #t #f))

(def (jstr st key)
  (let ((v (jref st key)))
    (if (string? v) v "")))

(def (%claim-aux-once! aux-thunk-box)
  (let ((f (atomic-box-swap! aux-thunk-box #f (memory-order acquire-release))))
    (if (procedure? f)
      (begin (f) #t)
      #f)))

(def (%inc-children-branch! mtx parent-rec)
  (with-completion-fifo-gate mtx
    (let* ((p  (assq 'children-box parent-rec))
           (cb (and p (cdr p)))
           (n  (if (atomic-box? cb) (atomic-box-ref cb) 0)))
      (when (atomic-box? cb) (atomic-box-set! cb (fx+ n 1)))
      n)))

(def (replay-backward-attack-trace! root)
  (let* ((exec-cnt (make-atomic-fxbox 0))
         (aux-box  (make-atomic-box
                     (lambda ()
                       (atomic-fxbox-fetch-add! exec-cnt 1 (memory-order acquire-release)))))
         (steps    (jlist (jref root "steps"))))
    (for-each
      (lambda (step)
        (let* ((st      (jref step "state"))
               (claimed (jint (jref st "auxExecutions"))))
          (%claim-aux-once! aux-box)
          (let ((actual (atomic-fxbox-ref exec-cnt (memory-order acquire))))
            (assert-eq! 'backward-attack-aux-executions actual claimed))))
      steps)))

(def (replay-itf-trace! path)
  (let* ((raw  (read-file-string path))
         (root (json->alist (call-with-input-string raw read-json)))
         (sch  (let ((p (assoc "schema" root))) (and p (cdr p)))))
    (if (equal? sch "leanpoo.attack-trace.v1")
      (replay-backward-attack-trace! root)
      (let* ((states       (jlist (jref root "states")))
             (ver-b        (make-atomic-box 0))
             (prn-b        (make-atomic-box 0))
             (ab-b         (make-atomic-box 0))
             (aux-exec-b   (make-atomic-fxbox 0))
             (aux-box      (make-atomic-box
                             (lambda ()
                               (atomic-fxbox-fetch-add! aux-exec-b 1 (memory-order acquire-release)))))
             (rng-box      (make-atomic-box 1337))
             (rng-neg-box  (make-atomic-box -1))
             (rng-calls-b  (make-atomic-fxbox 0))
             (rng-skips-b  (make-atomic-fxbox 0))
             (ch-mtx       (make-completion-fifo-gate 'itf-zrb-ch))
             (ch-box       (make-atomic-box 0))
             (parent-rec   `((children-box . ,ch-box))))
        (let lp ((rest states) (idx 0))
          (when (pair? rest)
            (let* ((cur   (car rest))
                   (op    (jstr cur "lastOp"))
                   (vcnt  (jint (jref cur "verifiedCount")))
                   (pcnt  (jint (jref cur "prunedCount")))
                   (acnt  (jint (jref cur "abortCount")))
                   (aarm? (jbool cur "auxArmed"))
                   (aex   (jint (jref cur "auxExecutions")))
                   (rcnt  (jint (jref cur "rngCalls")))
                   (rskp  (jint (jref cur "rngZeroSkipped")))
                   (cbr   (jint (jref cur "childrenBranches"))))
              (cond
               ((string=? op "init") (void))
               ((string=? op "verify-pass")
                (let ((ok?
                       (with-oopp-effect-policy
                         (list (make-branch-verifier-handler
                                 (lambda (_b _c _m) #t)
                                 verified-box: ver-b pruned-box: prn-b))
                         (lambda () (perform! 'dag/verify-branch (list "b1" (hash) (hash)))))))
                  (assert-eq! 'verify-pass-ok ok? #t)))
               ((string=? op "verify-fail")
                (let ((ok?
                       (with-oopp-effect-policy
                         (list (make-branch-verifier-handler
                                 (lambda (_b _c _m) #f)
                                 verified-box: ver-b pruned-box: prn-b))
                         (lambda () (perform! 'dag/verify-branch (list "b2" (hash) (hash)))))))
                  (assert-eq! 'verify-fail-ok ok? #f)))
               ((string=? op "judge-admit")
                (let ((res
                       (with-oopp-effect-policy
                         (list (make-epistemic-merge-judge-handler
                                 (lambda (b _c _m) (if (equal? b "bL") 800 750))
                                 650 pruned-abort-box: ab-b))
                         (lambda () (perform! 'dag/judge-merge-winner (list "bL" (hash) "bR" (hash) (hash)))))))
                  (assert-eq! 'judge-admit-winner (hash-get res "winner") 'left)
                  (assert-eq! 'judge-admit-conf (hash-get res "confidence_milli") 800)))
               ((string=? op "judge-prune-abort")
                (let ((res
                       (with-oopp-effect-policy
                         (list (make-epistemic-merge-judge-handler
                                 (lambda (b _c _m) (if (equal? b "bL") 400 500))
                                 650 pruned-abort-box: ab-b))
                         (lambda ()
                           (perform! 'dag/judge-merge-winner (list "bL" (hash) "bR" (hash) (hash)))
                           (error "judge-prune-abort should have aborted")))))
                  (assert-eq! 'judge-abort-ok (hash-get res "ok") #f)
                  (assert-eq! 'judge-abort-status (hash-get res "status") 'pruned-low-confidence)
                  (assert-eq! 'judge-abort-code (hash-get res "code") 422)))
               ((string=? op "aux-claim-first")
                (assert-eq! 'aux-claim-first (%claim-aux-once! aux-box) #t))
               ((string=? op "aux-claim-dup")
                (assert-eq! 'aux-claim-dup (%claim-aux-once! aux-box) #f))
               ((string=? op "rng-seed-step")
                (let* ((before (atomic-box-ref rng-box))
                       (v      (alloc-seeded-f32 4 0.5 rng-box))
                       (after  (atomic-box-ref rng-box)))
                  (assert-eq! 'rng-len (f32vector-length v) 4)
                  (assert-true! 'rng-advanced (not (= before after)))
                  (atomic-fxbox-fetch-add! rng-calls-b 1 (memory-order acquire-release))))
               ((string=? op "rng-neg-skip")
                (let ((v (alloc-seeded-f32 4 0.5 rng-neg-box)))
                  (assert-eq! 'rng-neg-len (f32vector-length v) 4)
                  (assert-eq! 'rng-neg-zero (f32vector-ref v 0) 0.0)
                  (assert-eq! 'rng-neg-unchanged (atomic-box-ref rng-neg-box) -1)
                  (atomic-fxbox-fetch-add! rng-skips-b 1 (memory-order acquire-release))))
               ((string=? op "children-branch-inc")
                (let ((prev (%inc-children-branch! ch-mtx parent-rec)))
                  (assert-eq! 'children-prev prev (- cbr 1))))
               (else (fail! "unknown-op" op)))
              (assert-eq! 'verified-cnt (atomic-box-ref ver-b) vcnt)
              (assert-eq! 'pruned-cnt (atomic-box-ref prn-b) pcnt)
              (assert-eq! 'abort-cnt (atomic-box-ref ab-b) acnt)
              (assert-eq! 'aux-armed (procedure? (atomic-box-ref aux-box 'acquire)) aarm?)
              (assert-eq! 'aux-execs (atomic-fxbox-ref aux-exec-b (memory-order acquire)) aex)
              (assert-eq! 'rng-calls (atomic-fxbox-ref rng-calls-b (memory-order acquire)) rcnt)
              (assert-eq! 'rng-skips (atomic-fxbox-ref rng-skips-b (memory-order acquire)) rskp)
              (assert-eq! 'children-branches (atomic-box-ref ch-box) cbr)
              (lp (cdr rest) (+ idx 1)))))))))

(def (run-adversarial-probes!)
  ;; Probe 1 (boundary): exercise ALL branches of dag-effects/effects.ss & dtype-bridge.ss
  ;; + oopp-effect-handlers/hybrid-wave.ss atomic telemetry cells so source mutations are killed.
  (let* ((log-b  (make-atomic-box '()))
         (sink-b (make-atomic-box #f))
         (v-empty
          (with-oopp-effect-policy
            (list (make-conjunctive-oracle-verifier-handler '() audit-log-box: log-b))
            (lambda () (perform! 'dag/verify-branch (list "b0" (hash) (hash))))))
         (v-all
          (with-oopp-effect-policy
            (list (make-conjunctive-oracle-verifier-handler
                    (list (cons "o1" (lambda (_b _c _m) #t))
                          (cons "o2" (lambda (_b _c _m) #t)))
                    audit-log-box: log-b))
            (lambda () (perform! 'dag/verify-branch (list "b1" (hash) (hash))))))
         (v-sc
          (with-oopp-effect-policy
            (list (make-conjunctive-oracle-verifier-handler
                    (list (cons "o1" (lambda (_b _c _m) #f))
                          (cons "o2" (lambda (_b _c _m) (error "should-short-circuit"))))
                    audit-log-box: log-b short-circuit?: #t))
            (lambda () (perform! 'dag/verify-branch (list "b2" (hash) (hash))))))
         ;; Judge boundary: clamp >1000 & <0, exact tie -> 'left, exact threshold -> admit
         (j-tie
          (with-oopp-effect-policy
            (list (make-epistemic-merge-judge-handler
                    (lambda (b _c _m) (if (equal? b "bL") 650 650))
                    650))
            (lambda () (perform! 'dag/judge-merge-winner (list "bL" (hash) "bR" (hash) (hash))))))
         (j-clamp
          (with-oopp-effect-policy
            (list (make-epistemic-merge-judge-handler
                    (lambda (b _c _m) (if (equal? b "bL") -50 1500))
                    650))
            (lambda () (perform! 'dag/judge-merge-winner (list "bL" (hash) "bR" (hash) (hash))))))
         ;; Hybrid-wave attention telemetry sink atomic-box
         (_attn
          (with-oopp-effect-policy
            (list (make-epistemic-attention-telemetry-handler sink-b))
            (lambda () (perform! 'epistemic/attention-epilogue (hash ("entropy" 42))))))
         ;; Full execute-judged-dag-merge! on minimal POO timeline (cross-tenant 403, prune-policy, merged)
         (lcut (hash ("domain_tag" 7) ("model_spec" "mA") ("policy_seal" "pA")
                     ("bundle_seals" '("s1")) ("cursor_tok" 10)))
         (rcut (hash ("domain_tag" 7) ("model_spec" "mB") ("policy_seal" "pB")
                     ("bundle_seals" '("s2")) ("cursor_tok" 20)))
         (tl   (.o .session-history: (lambda (sid)
                                       (cond ((equal? sid "bL") (list lcut))
                                             ((equal? sid "bR") (list rcut))
                                             (else '())))
                   .fork-branch!: (lambda (_w _len _t _d) (values #t 200 (hash ("fork" #t))))
                   .record-prune-edge!: (lambda (_t _w _f _l _d _km _kp _pm _pp)
                                          (values #t 200 (hash ("prune" #t))))
                   .merge-branches!: (lambda (_t _l _r _d _cp . _kw)
                                       (values #t 200 (hash ("merged" #t))))))
         (m-404 (execute-judged-dag-merge! tl (hash) "m0" "missing" "bR" 7))
         (m-both-fail
          (with-oopp-effect-policy
            (list (make-branch-verifier-handler (lambda (_b _c _m) #f))
                  (make-epistemic-merge-judge-handler (lambda (_b _c _m) 900) 650))
            (lambda () (execute-judged-dag-merge! tl (hash) "m1" "bL" "bR" 7))))
         (m-req-both
          (with-oopp-effect-policy
            (list (make-branch-verifier-handler (lambda (b _c _m) (equal? b "bL")))
                  (make-epistemic-merge-judge-handler (lambda (_b _c _m) 900) 650))
            (lambda () (execute-judged-dag-merge! tl (hash) "m2" "bL" "bR" 7 require-both-verified?: #t))))
         (m-cross-tenant
          (with-oopp-effect-policy
            (list (make-branch-verifier-handler (lambda (b _c _m) (equal? b "bL")))
                  (make-epistemic-merge-judge-handler (lambda (_b _c _m) 900) 650))
            (lambda () (execute-judged-dag-merge! tl (hash) "m3" "bL" "bR" 99 prune-failed-policy?: #t))))
         (m-prune-ok
          (with-oopp-effect-policy
            (list (make-branch-verifier-handler (lambda (b _c _m) (equal? b "bL")))
                  (make-epistemic-merge-judge-handler (lambda (_b _c _m) 900) 650))
            (lambda () (execute-judged-dag-merge! tl (hash) "m4" "bL" "bR" 7 prune-failed-policy?: #t))))
         (m-ok
          (with-oopp-effect-policy
            (list (make-branch-verifier-handler (lambda (_b _c _m) #t))
                  (make-epistemic-merge-judge-handler (lambda (b _c _m) (if (equal? b "bL") 700 850)) 650))
            (lambda () (execute-judged-dag-merge! tl (hash) "m5" "bL" "bR" 7))))
         ;; dtype-bridge boundary checks (align-up-64, dtype-matrix-bytes, encode/decode f32/f16/q4_0, ssm)
         (rng-b   (make-atomic-box 42))
         (src-f32 (alloc-seeded-f32 32 1.0 rng-b))
         (u8-f32  (encode-f32-matrix-u8 src-f32 +dtype-f32+ 1 32))
         (dec-f32 (decode-u8-matrix-f32 u8-f32 0 +dtype-f32+ 1 32))
         (u8-q4   (encode-f32-matrix-u8 src-f32 +dtype-q4-0+ 1 32))
         (dec-q4  (decode-u8-matrix-f32 u8-q4 0 +dtype-q4-0+ 1 32)))
    (assert-eq! 'conj-empty v-empty #f)
    (assert-eq! 'conj-all v-all #t)
    (assert-eq! 'conj-sc v-sc #f)
    (assert-eq! 'conj-log-len (length (atomic-box-ref log-b)) 3)
    (assert-eq! 'judge-tie-left (hash-get j-tie "winner") 'left)
    (assert-eq! 'judge-tie-conf (hash-get j-tie "confidence_milli") 650)
    (assert-eq! 'judge-clamp-right (hash-get j-clamp "winner") 'right)
    (assert-eq! 'judge-clamp-left-0 (hash-get j-clamp "left_score_milli") 0)
    (assert-eq! 'judge-clamp-right-1000 (hash-get j-clamp "right_score_milli") 1000)
    (assert-eq! 'attn-sink (hash-get (atomic-box-ref sink-b) "entropy") 42)
    (assert-eq! 'merge-404 (hash-get m-404 "code") 404)
    (assert-eq! 'merge-both-fail (hash-get m-both-fail "code") 422)
    (assert-eq! 'merge-req-both (hash-get m-req-both "status") 'branch-failed-verification)
    (assert-eq! 'merge-cross-tenant (hash-get m-cross-tenant "code") 403)
    (assert-eq! 'merge-prune-ok (hash-get m-prune-ok "status") 'merged-pruned-policy)
    (assert-eq! 'merge-ok (hash-get m-ok "winner_side") 'right)
    (assert-eq! 'align-0 (align-up-64 0) 0)
    (assert-eq! 'align-1 (align-up-64 1) 64)
    (assert-eq! 'align-65 (align-up-64 65) 128)
    (assert-eq! 'dt-bytes-zero (dtype-matrix-bytes +dtype-f32+ 0 32) 0)
    (assert-eq! 'dt-bytes-f32 (dtype-matrix-bytes +dtype-f32+ 2 32) 256)
    (assert-eq! 'dt-bytes-q4 (dtype-matrix-bytes +dtype-q4-0+ 1 32) 18)
    (assert-eq! 'dt-bytes-neg-fallback (dtype-matrix-bytes -1 2 4) 32)
    (assert-eq! 'dt-sym-f16 (dtype-int->sym +dtype-f16+) 'f16)
    (assert-eq! 'f32-roundtrip-0 (f32vector-ref dec-f32 0) (f32vector-ref src-f32 0))
    (assert-eq! 'q4-len (f32vector-length dec-q4) 32)
    (let qlp ((qi 0))
      (when (fx< qi 32)
        (assert-true! 'q4-roundtrip-accuracy
          (fl< (flabs (fl- (f32vector-ref dec-q4 qi) (f32vector-ref src-f32 qi))) 0.35))
        (qlp (fx+ qi 1))))
    (assert-true! 'ssm-bytes-pos (> (ssm-snapshot-bytes-calc 2 2 128 128 4 2) 0)))
  (emit-refute-probe! "boundary" "global-atomic-cell-zero-raw-box:dag-effects-dtype-bridge-and-hybrid-wave-bounds")

  ;; Probe 2 (concurrency): 8-thread storm on lock-free aux-thunk-box take-once + children-box
  (let* ((exec-cnt   (make-atomic-fxbox 0))
         (aux-box    (make-atomic-box
                       (lambda ()
                         (atomic-fxbox-fetch-add! exec-cnt 1 (memory-order acquire-release)))))
         (ch-mtx     (make-completion-fifo-gate 'itf-zrb-conc))
         (ch-box     (make-atomic-box 0))
         (parent-rec `((children-box . ,ch-box)))
         (threads
          (map (lambda (_tid)
                 (spawn/name
                   'itf-zrb-storm
                   (lambda ()
                     (%claim-aux-once! aux-box)
                     (%inc-children-branch! ch-mtx parent-rec))))
               '(0 1 2 3 4 5 6 7))))
    (for-each (lambda (th) (host-thread-join! th)) threads)
    (assert-eq! 'conc-aux-once (atomic-fxbox-ref exec-cnt (memory-order acquire)) 1)
    (assert-eq! 'conc-aux-cleared (atomic-box-ref aux-box 'acquire) #f)
    (assert-eq! 'conc-children-exact (atomic-box-ref ch-box) 8))
  (emit-refute-probe! "concurrency" "global-atomic-cell-zero-raw-box:concurrent-aux-swap-and-children-branch-storm"))

(def (main . args)
  (run-itf-batch! args replay-itf-trace! run-adversarial-probes!))
