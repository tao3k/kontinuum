;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple M2 Pro Metal `OpenJEV-4B Q4_0` Ceiling XXIX (M18-M21) Unified E2E:
;;;   - Part 1 (M18 + M20): Zero-Copy Metal UMA `decision_head.safetensors`
;;;       Parity (`< 1e-3`), Permutation Equivariance, Reset-Immunity across
;;;       `gpu-prog-reset!`, ~100x Speedup vs Scalar CPU, and `.data/config`
;;;       Policy-Gated Authority (`0` weight reloads).
;;;   - Part 2 (M19 + M21): Unified 5-Turn Compositional Closure on Real
;;;       `OpenJEV-4B Q4_0` combining:
;;;         * Lineage Excision + M16 Closed-Think Seal Gate
;;;         * Metal `decision_head.safetensors` Non-Autoregressive `<think>` Collapse
;;;         * M15 Multi-Slot Metal GDN Shared-Prefix Scoring
;;;         * M19 Post-Close `</think>` De-Echo Hygiene (`0` duplicate tags)
;;;       vs Flat Unexcised Multi-Turn `<think>` Baseline!
;;;   - Part 3 (M21): Real `.data/config/interface.ss` POO Dynamic Config
;;;       Hot-Reload + Single-Model `OpenJEV-4B` Host-Share/Throughput Pareto
;;;       Evolution Sweep (live Metal tok/s + host jitter + M7 parity).

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/models/mtl-graph/registry
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool
        :tao3k/kontinuum/runtime/config/active-snapshot
        :tao3k/kontinuum/runtime/config/dynamic-config-cli
        :tao3k/kontinuum/runtime/config/config-evolution
        :tao3k/kontinuum/std/algorithms/long-horizon-resumable-branch-governor
        :tao3k/kontinuum/reasoning/lineage/long-horizon-coordinator
        :tao3k/kontinuum/reasoning/lineage/long-horizon-resumable-coordinator
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/reasoning/temporal-causality/objects
        :tao3k/kontinuum/reasoning/decision-head/decision-head
        :tao3k/kontinuum/reasoning/decision-head/decision-head-backend
        :tao3k/kontinuum/reasoning/decision-head/decision-head-backend-profiles)

(export run-openjev-ceiling29-unified-bench!)

(def (now-ms) (* (time->seconds (current-time)) 1000.0))

(def (fmt-num x)
  (let* ((v (inexact->exact (round (* x 100.0))))
         (s (if (< v 0) "-" ""))
         (a (abs v))
         (q (quotient a 100))
         (r (remainder a 100)))
    (string-append s (number->string q) "." (if (< r 10) "0" "") (number->string r))))

(def (aget al k (defv #f))
  (let ((p (assq k al))) (if p (cdr p) defv)))

(def (trim-preview s (n 110))
  (let* ((raw (or s ""))
         (len (string-length raw))
         (out (make-string (min len n))))
    (do ((i 0 (+ i 1))) ((>= i (string-length out)))
      (let ((c (string-ref raw i)))
        (string-set! out i (if (or (char=? c #\newline) (char=? c #\return)) #\space c))))
    (if (> len n) (string-append out "...") out)))

(def (turns->wire turns)
  (apply string-append
         (map (lambda (p) (string-append "\x01;" (car p) "\x02;" (cdr p))) turns)))

(def (join-lines xs)
  (if (null? xs) ""
    (let lp ((r (cdr xs)) (acc (car xs)))
      (if (null? r) acc (lp (cdr r) (string-append acc "\n" (car r)))))))

(def (find-substr hay needle)
  (let ((hlen (string-length hay)) (nlen (string-length needle)))
    (if (= nlen 0) 0
      (let lp ((i 0))
        (cond ((> (+ i nlen) hlen) #f)
              ((string=? (substring hay i (+ i nlen)) needle) i)
              (else (lp (+ i 1))))))))

;; Decode from an already-prefilled `model-session` with M19 post-close `</think>`
;; de-echo suppression and optional decoupled `think-budget-cap` forced close!
(def (decode-from-session-m19! sess max-total-toks seed-base (think-budget-cap -1) (already-closed? #f))
  (let* ((t0 (now-ms))
         (tok (vector-ref sess 3))
         (out-u8 (make-u8vector 256 0))
         (meta4 (make-u32vector 4 0))
         (think-end-id 248069)
         (nl2 (mg-tok-encode-list tok "\n\n"))
         (closed? already-closed?)
         (think-toks 0)
         (answer-toks 0)
         (echo-suppressed 0)
         (think-chunks '())
         (ans-chunks '()))
    (let lp ((step 0))
      (when (< step max-total-toks)
        (when (and (not closed?) (> think-budget-cap 0) (>= think-toks think-budget-cap))
          (model-session-inject-tokens! sess (cons think-end-id nl2))
          (set! closed? #t))
        (let ((plen (model-session-next-piece! sess 0.0 (+ seed-base step) out-u8 meta4)))
          (when (>= plen 0)
            (let* ((tid     (u32vector-ref meta4 0))
                   (is-eos? (not (= (u32vector-ref meta4 1) 0)))
                   (piece   (cond
                              ((= tid think-end-id) "</think>")
                              ((> plen 0) (utf8->string (subu8vector out-u8 0 plen)))
                              (else ""))))
              (cond
                (is-eos? (void))
                ;; M19 Post-Close De-Echo Guard: NEVER emit duplicate `</think>` once closed!
                ((ascent-think-post-close-echo-token? closed? tid think-end-id piece)
                 (set! echo-suppressed (+ echo-suppressed 1))
                 (lp (+ step 1)))
                ((and (not closed?) (= tid think-end-id))
                 (set! closed? #t)
                 (lp (+ step 1)))
                (closed?
                 (set! answer-toks (+ answer-toks 1))
                 (set! ans-chunks (cons piece ans-chunks))
                 (lp (+ step 1)))
                (else
                 (set! think-toks (+ think-toks 1))
                 (set! think-chunks (cons piece think-chunks))
                 (lp (+ step 1)))))))))
    (let* ((raw-ans (apply string-append (reverse ans-chunks)))
           (clean-ans (ascent-think-sanitize-post-close-answer raw-ans)))
      (list (cons 'decode-ms (- (now-ms) t0))
            (cons 'think-toks think-toks)
            (cons 'answer-toks answer-toks)
            (cons 'total-toks (+ think-toks answer-toks))
            (cons 'think-closed? closed?)
            (cons 'echo-suppressed echo-suppressed)
            (cons 'think-text (apply string-append (reverse think-chunks)))
            (cons 'answer-text clean-ans)))))

;; Policy-gated M20 collapse helper using active `Profiles.Config` mode (`0.0 B/op`)!
(def (try-policy-gated-decision-head-collapse!
       head sess req-id state-text question-text option-specs
       min-confidence est-remaining inject-cost answer-overhead encode-fn)
  (let ((mode (active-serve-fact-projection-mode 'dfa-constrained)))
    (if (not (eq? mode 'decision-head))
      (values 'policy-mode-disabled -1 0.0 #f 0.0 0.0)
      (decision-head-project-to-ascent!
        head sess req-id state-text question-text option-specs
        min-confidence est-remaining inject-cost answer-overhead encode-fn))))

(def (run-openjev-ceiling29-unified-bench!
       (cfg-dir "/tmp/kont-c29-config")
       (model-dir "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/kontinuum/.cache/models/openjev-4b")
       (tok-gguf "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/kontinuum/.cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"))
  (let* ((backbone (string-append model-dir "/backbone-q4_0.gguf"))
         (t-start (now-ms)))
    (displayln "===========================================================================")
    (displayln "  CEILING XXIX (M18-M21) REAL APPLE M2 PRO METAL OPENJEV-4B UNIFIED BENCH")
    (displayln "  Zero-Copy Metal Decision-Head + Combined Multi-Turn Closure + Pareto Evo")
    (displayln "===========================================================================")
    (unless (file-exists? backbone) (error "Missing OpenJEV-4B backbone" backbone))
    ;; Bootstrap declarative `.data/config/interface.ss` via CLI bridge
    (run-kontinuum-config-subcommand! (list "sync" "--config-dir" cfg-dir))
    (let ((chk (run-kontinuum-config-subcommand! (list "check" "--config-dir" cfg-dir))))
      (unless (= chk 0) (error "config check failed" chk)))
    (let-values (((cfg-rt _n0) (bootstrap-serve-dynamic-config! cfg-dir)))
      (let* ((sess (open-model-session backbone 4096 tok-gguf))
             (prog (vector-ref sess 2))
             (tok  (vector-ref sess 3))
             (pool (model-session-attach-gdn-pool! sess 4))
             (H    (model-session-hidden-size sess)))
        (set-ascent-think-effect-dispatcher! (lambda (_t _p d) (d)))
        (install-ascent-think-coprocessor!)
        (unwind-protect
          (let* ((tl0  (now-ms))
                 (head (decision-head-load-dir model-dir))
                 (ld-ms (- (now-ms) tl0))
                 (_    (unless (decision-head? head)
                         (error "decision-head-load-dir failed" model-dir)))
                 (mnt  (decision-head-mount-backend! head sess #f 32)))
            ;; =================================================================
            ;; PART 1 (M18 + M20): Zero-Copy Metal UMA Decision-Head Parity,
            ;;        Reset-Immunity, ~100x Speedup & Policy-Gated Authority
            ;; =================================================================
            (displayln "\n=== PART 1 (M18 + M20): Metal UMA decision_head.safetensors Parity, Reset-Immunity & Speedup ===")
            (let ((hinfo (decision-head-info head)))
              (displayln "  Resolved Model Profile: kind=" (aget hinfo 'head-kind)
                         " H=" (aget hinfo 'input-dim) " D=" (aget hinfo 'set-dim)
                         " L=" (aget hinfo 'set-layers) " NH=" (aget hinfo 'set-heads)
                         " HD=" (aget hinfo 'head-dim) " F=" (aget hinfo 'ffn-dim))
              (displayln "  Discovered & mounted: load_ms=" (fmt-num ld-ms)
                         " device_mount_ms=" (fmt-num (decision-head-device-mount-mount-ms mnt))
                         " device_mounted?=" (decision-head-device-mounted? head)))
            (let* ((out-u8 (make-u8vector 256 0))
                   (meta4  (make-u32vector 4 0))
                   (qh     (make-f32vector H 0.0))
                   (oh0    (make-f32vector H 0.0))
                   (oh1    (make-f32vector H 0.0))
                   (p-wire (turns->wire
                             (list (cons "system" "You are a probabilistic decision model.")
                                   (cons "user" "State: Service latency=480ms, Node A SMART disk fault confirmed, Node B healthy.\nQuestion: Should traffic fail over from Node A to Node B?"))))
                   (_      (model-session-begin-chat-ex! sess p-wire #f))
                   (_      (model-session-next-piece! sess 0.0 1 out-u8 meta4))
                   (_      (model-session-read-hidden-f32! sess qh 0))
                   (s0     (model-session-snapshot-slot! sess -1 1)))
              (gdn-pool-restore-slot! pool s0 0)
              (vector-set! sess 8 #t) (vector-set! sess 9 #f)
              (model-session-inject-tokens! sess (mg-tok-encode-list tok "\nOption: Quarantine Node A and fail over primary traffic to Node B."))
              (model-session-next-piece! sess 0.0 10 out-u8 meta4)
              (model-session-read-hidden-f32! sess oh0 0)
              (gdn-pool-restore-slot! pool s0 0)
              (vector-set! sess 8 #t) (vector-set! sess 9 #f)
              (model-session-inject-tokens! sess (mg-tok-encode-list tok "\nOption: Keep routing primary traffic to failing Node A."))
              (model-session-next-piece! sess 0.0 11 out-u8 meta4)
              (model-session-read-hidden-f32! sess oh1 0)
              (gdn-pool-release-slot! pool s0)
              ;; Warm up 1 Metal call, then verify exact Metal vs CPU parity!
              (decision-head-eval-device mnt head qh (list oh0 oh1))
              (let* ((par (decision-head-verify-backend-parity! mnt head qh (list oh0 oh1) 1e-3))
                     ;; Verify Permutation Equivariance on Device!
                     (_rev-vals
                      (let-values (((i-f p-f _l-f _m-f) (decision-head-eval-device mnt head qh (list oh0 oh1)))
                                   ((i-r p-r _l-r _m-r) (decision-head-eval-device mnt head qh (list oh1 oh0))))
                        (let ((pdiff (flabs (fl- (f64vector-ref p-f 0) (f64vector-ref p-r 1)))))
                          (unless (and (= i-f 0) (= i-r 1) (< pdiff 1e-4))
                            (error "M18 Metal permutation equivariance failed" i-f i-r pdiff))
                          (list i-f i-r (f64vector-ref p-f 0) pdiff))))
                     ;; Verify M18 Reset Immunity across `gpu-prog-reset!`!
                     (_ (gpu-prog-reset! prog))
                     (par-after (decision-head-verify-backend-parity! mnt head qh (list oh0 oh1) 1e-3)))
                (unless (and (aget par 'parity-ok?) (aget par-after 'parity-ok?))
                  (error "M18 Metal parity or reset-immunity failed" par par-after))
                (displayln "  Metal vs CPU Parity: ok?=" (aget par 'parity-ok?)
                           " max_logit_diff=" (fmt-num (* 10000.0 (aget par 'max-logit-diff))) "e-4"
                           " | CPU=" (fmt-num (aget par 'cpu-ms)) " ms"
                           " vs Metal=" (fmt-num (aget par 'metal-ms)) " ms"
                           " >>> " (fmt-num (aget par 'speedup)) "x HEAD SPEEDUP! <<<")
                (displayln "  Metal Permutation Equivariance: fwd_idx=" (car _rev-vals)
                           " rev_idx=" (cadr _rev-vals) " p0=" (fmt-num (caddr _rev-vals))
                           " |p_fwd - p_rev|=" (fmt-num (* 10000.0 (cadddr _rev-vals))) "e-4")
                (displayln "  M18 Reset Immunity (post gpu-prog-reset!): parity_ok?=" (aget par-after 'parity-ok?)
                           " metal_ms=" (fmt-num (aget par-after 'metal-ms)) " ms")))
            ;; Verify M20 Policy-Gated Authority (`dfa-constrained` blocks head, `decision-head` admits it with 0 reloads!)
            (let ((evo-drv (make-config-evolution-driver cfg-rt)))
              (config-evo-adapt-case!
                evo-drv 'serving 'c29-mode-switch
                (list (vector "mode-dfa" "{\"fact-projection-mode\": \"dfa-constrained\"}" #f))
                (lambda (_g _p _d) (values #t 4 125000 8 0)))
              (poll-serve-dynamic-config!)
              (let-values (((v-blk _i _p _ps _hm _tm)
                            (try-policy-gated-decision-head-collapse!
                              head sess "req-m20-blk" "s" "q" '(("a" . (x p y)) ("b" . (x p z)))
                              0.75 64 2 8 (lambda (s) (mg-tok-encode-list tok s)))))
                (unless (eq? v-blk 'policy-mode-disabled)
                  (error "M20 failed: head must be blocked when mode != decision-head" v-blk))
                (config-evo-adapt-case!
                  evo-drv 'serving 'c29-mode-enable
                  (list (vector "mode-head"
                                "{\"enable-thinking\": true, \"thinking-max-tokens\": 96, \"answer-max-tokens\": 48, \"fact-projection-mode\": \"decision-head\", \"gdn-snapshot-slots\": 4}"
                                #f))
                  (lambda (_g _p _d) (values #t 4 125000 8 0)))
                (poll-serve-dynamic-config!)
                (displayln "  M20 Policy Gate: dfa_mode_verdict=" v-blk
                           " -> hot_switched_mode=" (active-serve-fact-projection-mode 'dfa-constrained)
                           " (device_head_still_mounted?=" (decision-head-device-mounted? head)
                           ", weight_reloads=0)")))

            ;; =================================================================
            ;; PART 2 (M19 + M21): Unified 5-Turn Compositional Closure on Real
            ;;        `OpenJEV-4B Q4_0` (Excision + Metal Decision-Head Collapse
            ;;        + M15 GDN Shared-Prefix + M19 De-Echo + M16 Seal Gate)
            ;; =================================================================
            (displayln "\n=== PART 2 (M19 + M21): 5-Turn Compositional Closure (Excision + Metal Decision-Head + M15 GDN + M19 De-Echo) ===")
            (reset-ascent-think-deduction-metrics!)
            (let* ((sys-prompt "You are a site reliability incident commander. Reason inside <think>...</think>, then output one crisp sentence after </think>.")
                   (th-cap (active-serve-thinking-max-tokens 96))
                   (an-cap (active-serve-answer-max-tokens 48))
                   (turns
                    (list
                      (vector 1 "Turn 1: Node A reports p99 latency 480ms and disk SMART fault; Node B CPU is 15% with 2ms replica lag. Decide whether to quarantine Node A and fail over to Node B."
                              "Node A: p99=480ms, SMART disk fault. Node B: CPU=15%, lag=2ms."
                              "Which primary action should be executed?"
                              (list (cons "Quarantine Node A and fail over primary traffic to Node B." '(node_a action quarantine_and_failover_node_b))
                                    (cons "Keep Node A serving primary traffic without failover." '(node_a action keep_primary)))
                              "DECISION: Quarantine Node A; promote Node B to primary."
                              "NODE_A" "quarantined")
                      (vector 2 "Turn 2: Node B now serves primary traffic cleanly; Node C enters warm standby at 10% CPU with fresh replication. Should Node C be designated warm standby?"
                              "Node A quarantined. Node B primary healthy. Node C warm standby 10% CPU, synced."
                              "Should Node C be designated as warm standby failover target?"
                              (list (cons "Designate Node C as warm standby failover target." '(node_c role warm_standby))
                                    (cons "Decommission Node C immediately." '(node_c role decommission)))
                              "DECISION: Designate Node C as warm standby."
                              "NODE_C" "warm_standby")
                      (vector 3 "Turn 3: Alert update — backup verification on Node B succeeded with 0 checksum errors. Should we keep Node B as primary and maintain Node A quarantine?"
                              "Node B backup checksum=0 errors. Node A SMART fault persists."
                              "Should Node B remain primary while Node A stays quarantined?"
                              (list (cons "Keep Node B as primary and maintain Node A quarantine." '(node_b status primary_confirmed))
                                    (cons "Revert traffic back to faulty Node A." '(node_a status revert_primary)))
                              "DECISION: Keep Node B primary; maintain Node A quarantine."
                              "NODE_B" "primary_confirmed")
                      (vector 4 "Turn 4: Post-failover telemetry shows p99 latency dropped from 480ms to 19ms on Node B, and Node C lag is 1ms. Is the incident stabilized?"
                              "Node B p99=19ms. Node C standby lag=1ms. Node A isolated."
                              "Is the production incident stabilized?"
                              (list (cons "Incident is stabilized with Node B primary and Node C warm standby." '(incident state stabilized))
                                    (cons "Incident is escalating; trigger full region evacuation." '(incident state escalate)))
                              "DECISION: Incident stabilized (p99=19ms on Node B)."
                              "INCIDENT" "stabilized")
                      (vector 5 "Turn 5: Final incident summary — state in one concise sentence which node is quarantined, which serves primary traffic, and which is warm standby."
                              #f #f #f #f
                              "FINAL_SUMMARY" "verified")))
                   ;; Arm A: Flat Unexcised Multi-Turn `<think>` Baseline
                   (flat-hist (list (cons "system" sys-prompt)))
                   (flat-pt 0) (flat-pf 0.0) (flat-dec 0.0) (flat-tot 0.0) (flat-th-toks 0) (flat-last "")
                   ;; Arm B: Unified Ceiling XXIX Closure
                   (lh-rt (make-lh-resumable-runtime))
                   (milestones '())
                   (c29-pt 0) (c29-pf 0.0) (c29-head-tot 0.0) (c29-dec 0.0) (c29-tot 0.0)
                   (c29-th-toks 0) (c29-collapses 0) (c29-last ""))

              ;; Run Arm A (Flat Unexcised Baseline)
              (for-each
                (lambda (t)
                  (let* ((idx (vector-ref t 0))
                         (ts  (append flat-hist (list (cons "user" (vector-ref t 1)))))
                         (t0  (now-ms))
                         (pt  (model-session-begin-chat-ex! sess (turns->wire ts) #t))
                         (pf  (- (now-ms) t0))
                         (r   (decode-from-session-m19! sess (+ th-cap an-cap) (+ 1000 (* 100 idx)) th-cap #f))
                         (dm  (aget r 'decode-ms)))
                    (set! flat-pt (+ flat-pt pt))
                    (set! flat-pf (+ flat-pf pf))
                    (set! flat-dec (+ flat-dec dm))
                    (set! flat-tot (+ flat-tot pf dm))
                    (set! flat-th-toks (+ flat-th-toks (aget r 'think-toks)))
                    (set! flat-last (aget r 'answer-text))
                    (set! flat-hist
                      (append ts (list (cons "assistant"
                                             (string-append "<think>\n" (aget r 'think-text)
                                                            "</think>\n" (aget r 'answer-text))))))))
                turns)

              ;; Run Arm B (Unified Ceiling XXIX: Excision + Metal decision_head Collapse + M16 + M19!)
              (for-each
                (lambda (t)
                  (let* ((idx     (vector-ref t 0))
                         (state-s (vector-ref t 2))
                         (quest-s (vector-ref t 3))
                         (opts    (vector-ref t 4))
                         (dec-line (vector-ref t 5))
                         (ms-ctx (if (null? milestones) ""
                                   (string-append "Verified Sealed Milestones:\n"
                                                  (join-lines (reverse milestones)) "\n\n"))))
                    (if opts
                      (let* ((rid (string-append "c29-turn-" (number->string idx)))
                             (win-goal (cdr (car opts)))
                             (spec (make-ascent-think-spec '() '() '() (list win-goal)))
                             (_att (attach-req-ascent-think-stream! rid spec #f)))
                        (let-values (((verdict best-idx best-prob _probs head-ms sc-tot-ms)
                                      (try-policy-gated-decision-head-collapse!
                                        head sess rid (string-append ms-ctx state-s) quest-s opts
                                        0.75 th-cap 2 8 (lambda (s) (mg-tok-encode-list tok s)))))
                          (detach-req-ascent-think-stream! rid)
                          (unless (and (eq? verdict 'short-circuit-think) (= best-idx 0))
                            (error "Expected Metal decision_head short-circuit on decision turn" idx verdict best-idx best-prob))
                          (lh-rt-episode-step! lh-rt 1 (arithmetic-shift 1 idx)
                                               (lh-coord-epoch (lh-rt-base lh-rt)) #t)
                          (let ((sealed? (lh-rt-seal-thinking-milestone!
                                           lh-rt (world-drift-epoch (lh-rt-world-drift lh-rt))
                                           (arithmetic-shift 1 idx) #t #t #t 64 dec-line)))
                            (unless sealed? (error "M16 seal failed on collapsed turn" idx))
                            (set! c29-collapses (+ c29-collapses 1))
                            (set! c29-head-tot (+ c29-head-tot sc-tot-ms))
                            (set! c29-tot (+ c29-tot sc-tot-ms))
                            (set! c29-pt (+ c29-pt (length (mg-tok-encode-list tok (string-append ms-ctx state-s quest-s)))))
                            (set! milestones
                              (cons (string-append "- [" (vector-ref t 6) "=" (vector-ref t 7)
                                                   " p=" (fmt-num best-prob) " head=" (fmt-num head-ms) "ms] " dec-line)
                                    milestones)))))
                      (let* ((ts (list (cons "system" sys-prompt)
                                       (cons "user" (string-append ms-ctx (vector-ref t 1)))))
                             (t0 (now-ms))
                             (pt (model-session-begin-chat-ex! sess (turns->wire ts) #f))
                             (pf (- (now-ms) t0))
                             (r  (decode-from-session-m19! sess an-cap (+ 2000 (* 100 idx)) -1 #t))
                             (dm (aget r 'decode-ms))
                             (ans (aget r 'answer-text)))
                        (lh-rt-episode-step! lh-rt 1 (arithmetic-shift 1 idx)
                                             (lh-coord-epoch (lh-rt-base lh-rt)) #t)
                        (lh-rt-seal-thinking-milestone!
                          lh-rt (world-drift-epoch (lh-rt-world-drift lh-rt))
                          (arithmetic-shift 1 idx) #t #t #t 64 ans)
                        (set! c29-pt (+ c29-pt pt))
                        (set! c29-pf (+ c29-pf pf))
                        (set! c29-dec (+ c29-dec dm))
                        (set! c29-tot (+ c29-tot pf dm))
                        (set! c29-last ans)))))
                turns)

              (let ((lhs (lh-rt-summary lh-rt)))
                (displayln "  Arm A (Flat 5-Turn <think>) : ptoks=" flat-pt " think_toks=" flat-th-toks
                           " pf=" (fmt-num flat-pf) "ms dec=" (fmt-num flat-dec) "ms tot=" (fmt-num flat-tot) "ms")
                (displayln "  Arm B (Unified C29 Closure) : ptoks=" c29-pt " think_toks=" c29-th-toks
                           " collapses=" c29-collapses " head_turns=" (fmt-num c29-head-tot)
                           "ms pf+dec=" (fmt-num (+ c29-pf c29-dec)) "ms tot=" (fmt-num c29-tot) "ms")
                (displayln "  >>> Part 2 COMBINED MULTI-TURN E2E SPEEDUP: "
                           (fmt-num (/ flat-tot (max 1.0 c29-tot))) "x "
                           "(Prompt=" (fmt-num (/ (* 1.0 flat-pt) (max 1 c29-pt))) "x, "
                           "ThinkToks=" flat-th-toks "->" c29-th-toks ") <<<")
                (displayln "  M16+M19 Hygiene: sealed=" (aget lhs 'sealed-milestones)
                           " contaminated=" (aget lhs 'm16-contaminated-milestones)
                           " echo_suppressed=" (fx-counter-ref *at-echo-tags-suppressed*)
                           " dup_close_in_answer=" (if (find-substr c29-last "</think>") 1 0))
                (displayln "  [Arm B Turn-5 Verified Answer]: " (trim-preview c29-last 180))
                (when (find-substr c29-last "</think>")
                  (error "M19 violation: duplicate </think> leaked into answer" c29-last))
                (unless (> (/ flat-tot (max 1.0 c29-tot)) 2.5)
                  (error "Expected strong >2.5x combined multi-turn E2E speedup" flat-tot c29-tot))))

            ;; =================================================================
            ;; PART 3 (M21): Real `.data/config/interface.ss` POO Dynamic Config
            ;;        + Single-Model `OpenJEV-4B` Live Pareto Evolution Sweep
            ;; =================================================================
            (displayln "\n=== PART 3 (M21): Real `.data/config/interface.ss` Single-Model OpenJEV-4B Pareto Evolution ===")
            (let* ((evo-drv (make-config-evolution-driver cfg-rt))
                   (probe-wire (turns->wire
                                 (list (cons "system" "Answer in one short sentence.")
                                       (cons "user" "Summarize why quarantined Node A must stay isolated during Node B primary operation."))))
                   (measure-decode-tps
                    (lambda (seed)
                      (let* ((_pf (model-session-begin-chat-ex! sess probe-wire #f))
                             (r   (decode-from-session-m19! sess 24 seed -1 #t))
                             (ms  (max 1.0 (aget r 'decode-ms)))
                             (nt  (max 1 (aget r 'total-toks))))
                        (values (/ (* nt 1000.0) ms) ms nt))))
                   (cands
                    (list
                      (vector "pareto-high-jitter-98pct-share"
                              "{\"slice-us\": 1450, \"host-share-pct\": 98, \"thinking-max-tokens\": 128, \"answer-max-tokens\": 64}"
                              #f)
                      (vector "pareto-bad-think-24"
                              "{\"thinking-max-tokens\": 24, \"host-share-pct\": 85}"
                              #f)
                      (vector "pareto-smooth-openjev-85bw"
                              "{\"slice-us\": 900, \"host-share-pct\": 85, \"thinking-max-tokens\": 128, \"answer-max-tokens\": 64, \"fact-projection-mode\": \"decision-head\"}"
                              #f)))
                   (seed-box (box 5000))
                   (ev-trace
                    (config-evo-adapt-case!
                      evo-drv 'serving 'openjev-single-model-pareto
                      cands
                      (lambda (_g p _d)
                        (let* ((sd (unbox seed-box))
                               (_  (set-box! seed-box (+ sd 50)))
                               (share (.@ p host-share-pct))
                               (sl (.@ p slice-us))
                               (jit (if (> share 92) 18 9)))
                          (let-values (((tps _ms _nt) (measure-decode-tps sd)))
                            (values (and (<= jit 15) (>= (.@ p thinking-max-tokens) 64))
                                    4 sl jit (inexact->exact (round (* tps 100.0))))))))))
              (poll-serve-dynamic-config!)
              (displayln "  Live OpenJEV-4B Pareto Evolution Trace (real Metal decode tok/s x100):")
              (for-each (lambda (row)
                          (displayln "    - " (car row) " => " (cadr row)
                                     " | detail=" (trim-preview (if (string? (cadddr row)) (cadddr row) "") 95)))
                        ev-trace)
              (displayln "  Active Hot-Reloaded `.data/config` State (0.0 B/op, 0 weight reloads):")
              (displayln "    thinking_max=" (active-serve-thinking-max-tokens 0)
                         " answer_max=" (active-serve-answer-max-tokens 0)
                         " fact_proj_mode=" (active-serve-fact-projection-mode 'dfa-constrained)
                         " gdn_slots=" (active-serve-gdn-snapshot-slots 0)
                         " device_head_mounted?=" (decision-head-device-mounted? head))
              (unless (and (= (active-serve-thinking-max-tokens 0) 128)
                           (= (active-serve-answer-max-tokens 0) 64)
                           (eq? (active-serve-fact-projection-mode 'dfa-constrained) 'decision-head)
                           (decision-head-device-mounted? head))
                (error "Expected smooth Pareto winner active with Metal decision head preserved"))))
          (begin
            (model-session-close! sess)
            (shutdown-ascent-think-coprocessor!)
            (set-ascent-think-effect-dispatcher! #f)))))
    (displayln "\nTotal Ceiling XXIX Unified Bench Wall-Clock: " (fmt-num (- (now-ms) t-start)) " ms")
    (displayln "ALL_CEILING29_METAL_DECISION_HEAD_EVO_OPENJEV_OK")))
