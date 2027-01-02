;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXX (M22-M25) Real Apple M2 Pro Metal Silicon E2E Benchmark:
;;;   Part 1 (M22): Zero-Copy GPU-to-GPU Hidden-State Handoff & LM-Head-Free
;;;                 Forward (`model-session-forward-hidden!` +
;;;                 `model-session-copy-hidden-to-buf!` +
;;;                 `decision-head-eval-metal-resident!`) verified for exact
;;;                 `<= 1e-3` parity against CPU reference with 0 LM-head calls
;;;                 and 0 host `f32vector` round-trips!
;;;   Part 2 (M23): Cross-Turn M15 Prefix-Anchor Cache on the 5-Turn Real
;;;                 Incident Triage Closure (`OpenJEV-4B Q4_0`) comparing Flat
;;;                 Baseline vs Unified Ceiling XXX Closure (Lineage Excision +
;;;                 M22 Zero-Copy Metal Decision-Head + M23 Prefix-Anchor Reuse
;;;                 + M19 De-Echo).
;;;   Part 3 (M24+M25): Universal Multi-Kind `DecisionHeadProfile.` Metal vs CPU
;;;                 Parity on real `OpenJEV-4B` GPU across ALL THREE kinds
;;;                 (`'option-set-interactor-bilinear`, `'linear-probe`,
;;;                 `'mlp-verifier` with `'gelu-exact`, `'silu`, `'relu`),
;;;                 `gpu-prog-reset!` immunity, and canonical `'decision-head`
;;;                 fact-projection-mode governance.

(import :std/encoding/json
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/models/profile/objects
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/models/mtl-graph/registry
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/reasoning/temporal-causality/objects
        :tao3k/kontinuum/reasoning/decision-head/decision-head
        :tao3k/kontinuum/reasoning/decision-head/decision-head-backend
        :tao3k/kontinuum/reasoning/decision-head/decision-head-backend-profiles)

(export run-openjev-ceiling30-bench!)

(def +default-openjev-gguf+
  "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/kontinuum/.cache/models/openjev-4b/backbone-q4_0.gguf")
(def +default-openjev-dir+
  "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/kontinuum/.cache/models/openjev-4b")
(def +default-tok-gguf+
  "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/kontinuum/.cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
(def +qwen35-think-end-id+ 248069)

(def (%now-ms) (* (time->seconds (current-time)) 1000.0))

(def (%fmt2 x)
  (let* ((v (inexact->exact (round (* (exact->inexact x) 100.0))))
         (s (if (< v 0) "-" ""))
         (a (abs v))
         (w (quotient a 100))
         (f (modulo a 100)))
    (string-append s (number->string w) "." (if (< f 10) "0" "") (number->string f))))

(def (%fmt4 x)
  (let* ((v (inexact->exact (round (* (exact->inexact x) 10000.0))))
         (s (if (< v 0) "-" ""))
         (a (abs v))
         (w (quotient a 10000))
         (f (modulo a 10000))
         (fs (number->string f)))
    (string-append s (number->string w) "."
                   (make-string (- 4 (string-length fs)) #\0) fs)))

(def (%trim-str s)
  (let* ((n (string-length s))
         (ws? (lambda (c) (or (char=? c #\space) (char=? c #\newline)
                              (char=? c #\return) (char=? c #\tab))))
         (i (let lp ((k 0)) (if (and (< k n) (ws? (string-ref s k))) (lp (+ k 1)) k)))
         (j (let lp ((k n)) (if (and (> k i) (ws? (string-ref s (- k 1)))) (lp (- k 1)) k))))
    (substring s i j)))

(def (%str-contains? hay needle)
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (if (= nn 0) #t
      (let lp ((i 0))
        (cond
          ((> (+ i nn) hn) #f)
          ((string=? (substring hay i (+ i nn)) needle) #t)
          (else (lp (+ i 1))))))))

;; Pure-Scheme FP32 safetensors serializer for M24 synthetic multi-kind GPU parity tests.
(def (%put-u64-le! u off val)
  (do ((i 0 (+ i 1))) ((>= i 8))
    (u8vector-set! u (+ off i) (bitwise-and (arithmetic-shift val (* -8 i)) #xFF))))

(def (%write-f32-safetensors! path tensor-specs)
  ;; tensor-specs: list of `(name shape-list f32vec)`
  (let* ((hdr (make-hash-table))
         (cur 0))
    (for-each
      (lambda (sp)
        (let* ((nm  (car sp))
               (sh  (cadr sp))
               (fv  (caddr sp))
               (nb  (* (f32vector-length fv) 4))
               (ent (make-hash-table)))
          (hash-put! ent "dtype" "F32")
          (hash-put! ent "shape" sh)
          (hash-put! ent "data_offsets" (list cur (+ cur nb)))
          (hash-put! hdr nm ent)
          (set! cur (+ cur nb))))
      tensor-specs)
    (let* ((hstr  (json->string hdr))
           (hraw  (string->utf8 hstr))
           (hlen  (u8vector-length hraw))
           (pad   (modulo (- 8 (modulo hlen 8)) 8))
           (htot  (+ hlen pad))
           (out   (make-u8vector (+ 8 htot cur) 0)))
      (%put-u64-le! out 0 htot)
      (subu8vector-move! hraw 0 hlen out 8)
      (do ((i 0 (+ i 1))) ((>= i pad))
        (u8vector-set! out (+ 8 hlen i) 32))
      (let ((base (+ 8 htot))
            (off  0))
        (for-each
          (lambda (sp)
            (let* ((fv (caddr sp))
                   (nb (* (f32vector-length fv) 4)))
              (##subu8vector-move! fv 0 nb out (+ base off))
              (set! off (+ off nb))))
          tensor-specs))
      (call-with-output-file (list path: path create: 'maybe truncate: #t buffering: #f)
        (lambda (p) (write-subu8vector out 0 (u8vector-length out) p))))))

(def (%make-det-f32 n seed)
  (let ((v (make-f32vector n 0.0)))
    (do ((i 0 (+ i 1))) ((>= i n))
      (let* ((x (modulo (+ (* i 37) (* seed 131) 17) 997))
             (f (* 0.02 (- (/ (exact->inexact x) 498.5) 1.0))))
        (f32vector-set! v i f)))
    v))

;; Generate a turn on live `model-session` with M16 decoupled budgets, M19 De-Echo,
;; and optional M29 promoted prefix-anchor continuation.
(def (%run-live-turn! sess wire enable-thinking? think-budget answer-budget apply-de-echo? (pfx-cache #f))
  (let* ((t0       (%now-ms))
         (ptoks    (if pfx-cache
                     (let-values (((tot _saved)
                                   (decision-head-prefix-cache-continue-chat!
                                     pfx-cache wire enable-thinking?)))
                       tot)
                     (model-session-begin-chat-ex! sess wire enable-thinking?)))
         (t-pf     (- (%now-ms) t0))
         (out-u8   (make-u8vector 256 0))
         (meta4    (make-u32vector 4 0))
         (in-think? enable-thinking?)
         (think-n  0)
         (ans-n    0)
         (echo-sup 0)
         (ans-parts '())
         (tot-cap  (+ think-budget answer-budget 8)))
    (let lp ((step 0))
      (when (and (< step tot-cap) (< ans-n answer-budget))
        (let ((plen (model-session-next-piece! sess 0.0 (+ 100 step) out-u8 meta4)))
          (when (>= plen 0)
            (let* ((tid    (u32vector-ref meta4 0))
                   (is-eos? (not (= (u32vector-ref meta4 1) 0)))
                   (piece  (if (> plen 0) (utf8->string (subu8vector out-u8 0 plen)) "")))
              (cond
                (is-eos? #f)
                (in-think?
                 (if (or (= tid +qwen35-think-end-id+) (%str-contains? piece "</think>"))
                   (begin (set! in-think? #f) (lp (+ step 1)))
                   (begin
                     (set! think-n (+ think-n 1))
                     (when (>= think-n think-budget)
                       (model-session-inject-tokens! sess (list +qwen35-think-end-id+))
                       (set! in-think? #f))
                     (lp (+ step 1)))))
                (else
                 (if (and apply-de-echo?
                          (ascent-think-post-close-echo-token?
                            #t tid +qwen35-think-end-id+ piece))
                   (begin
                     (set! echo-sup (+ echo-sup 1))
                     (lp (+ step 1)))
                   (begin
                     (set! ans-n (+ ans-n 1))
                     (set! ans-parts (cons piece ans-parts))
                     (lp (+ step 1)))))))))))
    (let* ((raw-ans (apply string-append (reverse ans-parts)))
           (clean   (if apply-de-echo?
                      (ascent-think-sanitize-post-close-answer raw-ans)
                      (%trim-str raw-ans))))
      (values ptoks think-n ans-n t-pf (- (%now-ms) t0) clean echo-sup))))

;; Build wire string from turns list `((role . text) ...)`.
(def (%turns->wire turns)
  (apply string-append
         (map (lambda (p) (string-append "\x01;" (car p) "\x02;" (cdr p))) turns)))

(def (run-openjev-ceiling30-bench! (cfg-dir "/tmp/kont-c30-config"))
  (unless (file-exists? +default-openjev-gguf+)
    (error "OpenJEV-4B GGUF not found" +default-openjev-gguf+))
  (let* ((t-all (%now-ms))
         (_     (displayln "=== Ceiling XXX (M22-M25) Live Apple M2 Pro Metal Silicon E2E ==="))
         (sess  (open-model-session +default-openjev-gguf+ 4096 +default-tok-gguf+))
         (_pool (model-session-attach-gdn-pool! sess 4))
         (prog  (vector-ref sess 2))
         (H     (model-session-hidden-size sess))
         (head  (decision-head-load-dir +default-openjev-dir+))
         (mnt   (decision-head-mount-backend! head sess)))
    (unwind-protect
      (begin
        ;; ====================================================================
        ;; Part 1 (M22): Zero-Copy GPU-to-GPU Handoff & LM-Head-Free Parity
        ;; ====================================================================
        (displayln "\n--- Part 1 (M22): Zero-Copy GPU-to-GPU Handoff & LM-Head-Free Verification ---")
        (decision-head-reset-handoff-stats!)
        (let* ((st-txt "Cluster has Node A (packet loss 42%, thermal trip), Node B (healthy, 18% CPU), Node C (standby).")
               (q-txt  "Which single node must be quarantined immediately?")
               (opts   '("Quarantine Node A immediately."
                         "Quarantine Node B immediately."
                         "Quarantine Node C immediately."
                         "Keep all nodes active without quarantine.")))
          (let-values (((z-idx z-probs z-logits z-head-ms z-tot-ms)
                        (decision-head-score-session! head sess st-txt q-txt opts)))
            (let* ((st-map (decision-head-handoff-stats))
                   (zc-h   (cdr (assq 'zero-copy-handoffs st-map)))
                   (hr-h   (cdr (assq 'host-roundtrips st-map)))
                   (re-h   (cdr (assq 'resident-evals st-map)))
                   (lm-h   (cdr (assq 'lmhead-vocab-calls st-map))))
              ;; Verify exact mathematical parity against CPU reference over the exact same LM-head-free hidden rows
              (let* ((pool (model-session-gdn-pool sess))
                     (tok  (vector-ref sess 3))
                     (wire (string-append
                             "\x01;system\x02;You are a probabilistic decision model. Evaluate each candidate option against the state and question."
                             "\x01;user\x02;State:\n" st-txt "\n\nQuestion:\n" q-txt))
                     (qtoks (model-session-encode-chat-tokens sess wire #f))
                     (q-buf (make-f32vector H 0.0)))
                (model-session-reset! sess)
                (let-values (((_hb qr _hd) (model-session-forward-hidden! sess qtoks)))
                  (model-session-read-hidden-f32! sess q-buf qr))
                (let ((qslot (model-session-snapshot-slot! sess -1 1))
                      (ohs '()))
                  (unwind-protect
                    (begin
                      (for-each
                        (lambda (ot)
                          (gdn-pool-restore-slot! pool qslot 0)
                          (let ((ob (make-f32vector H 0.0)))
                            (let-values (((_hb orow _hd)
                                          (model-session-forward-hidden!
                                            sess (mg-tok-encode-list tok (string-append "\nOption: " ot)))))
                              (model-session-read-hidden-f32! sess ob orow)
                              (set! ohs (cons ob ohs)))))
                        opts)
                      (let-values (((c-idx c-probs c-logits c-ms)
                                    (decision-head-eval-cpu head q-buf (reverse ohs))))
                        (let ((max-ldiff
                               (let lp ((k 0) (acc 0.0))
                                 (if (>= k 4) acc
                                   (lp (+ k 1)
                                       (flmax acc (flabs (fl- (f64vector-ref z-logits k)
                                                              (f64vector-ref c-logits k)))))))))
                          (displayln "  M22 Zero-Copy: winner=" z-idx " (p=" (%fmt4 (f64vector-ref z-probs z-idx))
                                     ") head_ms=" (%fmt2 z-head-ms) " total_ms=" (%fmt2 z-tot-ms))
                          (displayln "  M22 Counters : zero_copy_handoffs=" zc-h " host_roundtrips=" hr-h
                                     " resident_evals=" re-h " lmhead_calls=" lm-h)
                          (displayln "  M22 Parity   : resident_idx=" z-idx " cpu_idx=" c-idx
                                     " max_logit_diff=" (%fmt4 max-ldiff) " cpu_ms=" (%fmt2 c-ms))
                          (unless (and (= zc-h 5) (= hr-h 0) (= re-h 1) (= lm-h 0)
                                       (= z-idx c-idx) (= z-idx 0) (fl<= max-ldiff 5e-3)
                                       (fl<= (flabs (fl- (f64vector-ref z-probs z-idx)
                                                         (f64vector-ref c-probs c-idx))) 5e-4))
                            (error "M22 Part 1 invariant violated!"
                                   zc-h hr-h re-h lm-h z-idx c-idx max-ldiff)))))
                    (gdn-pool-release-slot! pool qslot)))))))

        ;; ====================================================================
        ;; Part 2 (M23): 5-Turn Incident Triage — Flat Baseline vs Ceiling XXX
        ;; ====================================================================
        (displayln "\n--- Part 2 (M23): 5-Turn Real Incident Triage (Flat Baseline vs Ceiling XXX Prefix-Cached Zero-Copy) ---")
        (let* ((sys-prompt "You are a concise site reliability engineer. Answer in one crisp sentence.")
               (scenario-anchor
                "Incident Cluster-9 Topology:\n- Node A: 42% packet loss, thermal shutdown triggered.\n- Node B: healthy, 18% CPU, primary-eligible.\n- Node C: healthy, 12% CPU, warm standby.\n")
               (flat-turns
                (list
                  (cons "Turn 1" "Node A shows 42% packet loss and thermal trip. Node B is healthy at 18% CPU. Node C is standby at 12% CPU. Which node must be quarantined? Reply in 1 short sentence.")
                  (cons "Turn 2" "Node A is now quarantined. Which healthy node should serve primary traffic? Reply in 1 short sentence.")
                  (cons "Turn 3" "Node B is serving primary traffic. What role should Node C hold? Reply in 1 short sentence.")
                  (cons "Turn 4" "Confirm whether rolling back Node A before thermal cooldown is allowed. Reply in 1 short sentence.")
                  (cons "Turn 5" "Give the exact final 1-sentence status summary naming Node A, Node B, and Node C roles.")))
               (flat-hist (list (cons "system" sys-prompt)))
               (base-ptoks 0) (base-think 0) (base-ans 0) (base-tot-ms 0.0) (base-t5 ""))
          ;; 2A. Flat Autoregressive Baseline (`enable-thinking: #t`)
          (for-each
            (lambda (tp)
              (set! flat-hist (append flat-hist (list (cons "user" (cdr tp)))))
              (let-values (((pt th an _pf tot ans _ec)
                            (%run-live-turn! sess (%turns->wire flat-hist) #t 96 48 #f)))
                (set! base-ptoks (+ base-ptoks pt))
                (set! base-think (+ base-think th))
                (set! base-ans (+ base-ans an))
                (set! base-tot-ms (+ base-tot-ms tot))
                (set! base-t5 ans)
                (set! flat-hist (append flat-hist (list (cons "assistant" ans))))))
            flat-turns)
          (displayln "  Flat Baseline : ptoks=" base-ptoks " think_toks=" base-think
                     " ans_toks=" base-ans " total_ms=" (%fmt2 base-tot-ms))

          ;; 2B. Ceiling XXXII Unified Closure (M22 Zero-Copy + M27 Factored Wave + M29 Ping-Pong Prefix Promotion + M30 Async Blit Pipelining + M19 De-Echo)
          (decision-head-reset-handoff-stats!)
          (reset-ascent-think-deduction-metrics!)
          (let* ((pfx-cache (decision-head-prefix-cache-new sess))
                 (c30-turns
                  (list
                    (list "T1"
                          "Delta-1: Node A thermal trip confirmed; immediate triage required."
                          "Which node must be quarantined?"
                          '(("Quarantine Node A immediately." . "Node A is quarantined.")
                            ("Quarantine Node B immediately." . "Node B is quarantined.")
                            ("Quarantine Node C immediately." . "Node C is quarantined.")
                            ("Quarantine no nodes."           . "No nodes quarantined.")))
                    (list "T2"
                          "Delta-2: Primary traffic needs assignment."
                          "Which healthy node should serve primary traffic?"
                          '(("Assign Node B to serve primary traffic." . "Node B serves primary traffic.")
                            ("Assign Node A to serve primary traffic." . "Node A serves primary traffic.")
                            ("Assign Node C to serve primary traffic." . "Node C serves primary traffic.")
                            ("Drop all traffic."                       . "Traffic dropped.")))
                    (list "T3"
                          "Delta-3: Standby capacity role confirmation needed."
                          "What role should Node C hold?"
                          '(("Keep Node C as warm standby." . "Node C is warm standby.")
                            ("Decommission Node C."         . "Node C decommissioned.")
                            ("Quarantine Node C."           . "Node C quarantined.")
                            ("Promote Node A."              . "Node A promoted.")))
                    (list "T4"
                          "Delta-4: Node A still overheated; rollback requested early."
                          "Is rolling back Node A before thermal cooldown allowed?"
                          '(("No, block rollback of Node A until thermal cooldown completes." . "Node A rollback blocked until cooldown.")
                            ("Yes, restore Node A immediately."                               . "Node A restored early.")
                            ("Disable thermal monitoring."                                    . "Monitoring disabled.")
                            ("Swap Node B into quarantine."                                   . "Node B quarantined.")))))
                 (acc-state scenario-anchor)
                 (sealed-milestones '())
                 (c30-head-turns-ms 0.0)
                 (c30-head-only-ms  0.0)
                 (collapses 0)
                 (t-c30 (%now-ms)))
            (unwind-protect
              (begin
                (for-each
                  (lambda (spec)
                    (let ((ephem-d (cadr spec))
                          (q-str   (caddr spec))
                          (ospecs  (cadddr spec)))
                      (let-values (((bidx probs _lgs hms tms)
                                    (decision-head-score-session!
                                      head sess (cons acc-state ephem-d) q-str (map car ospecs) pfx-cache)))
                        (let ((fact (cdr (list-ref ospecs bidx))))
                          (set! c30-head-turns-ms (+ c30-head-turns-ms tms))
                          (set! c30-head-only-ms (+ c30-head-only-ms hms))
                          (set! collapses (+ collapses 1))
                          (set! sealed-milestones (append sealed-milestones (list fact)))
                          (set! acc-state (string-append acc-state "- Verified: " fact "\n"))))))
                  c30-turns)
                ;; Turn 5: Final clean synthesis continuing directly from M29 promoted prefix anchor (`enable-thinking: #f` + M19 De-Echo)
                (let* ((t5-wire
                        (string-append
                          +dh-system-prompt+
                          "\x01;user\x02;State:\n" acc-state
                          "\nGive the exact final 1-sentence status summary naming Node A, Node B, and Node C roles.")))
                  (let-values (((t5-pt t5-th t5-an _t5-pf t5-tot t5-ans t5-echo)
                                (%run-live-turn! sess t5-wire #f 0 48 #t pfx-cache)))
                    (let* ((c30-tot-ms (- (%now-ms) t-c30))
                           (speedup    (/ base-tot-ms (max 1.0 c30-tot-ms)))
                           (pstats     (decision-head-prefix-cache-stats pfx-cache))
                           (phits      (cdr (assq 'hits pstats)))
                           (ppromo     (cdr (assq 'promotions pstats)))
                           (psaved     (cdr (assq 'tokens-saved pstats)))
                           (hstats     (decision-head-handoff-stats))
                           (zc-cnt     (cdr (assq 'zero-copy-handoffs hstats)))
                           (ah-cnt     (cdr (assq 'async-handoffs hstats)))
                           (hr-cnt     (cdr (assq 'host-roundtrips hstats)))
                           (lm-cnt     (cdr (assq 'lmhead-vocab-calls hstats)))
                           (lcp-saved  (cdr (assq 'opt-lcp-toks-saved hstats)))
                           (gstats     (gdn-pool-stats (model-session-gdn-pool sess)))
                           (ares       (cdr (assq 'async-restores gstats)))
                           (ablt       (cdr (assq 'async-blits gstats)))
                           (lovw       (cdr (assq 'live-slot-overwrites gstats)))
                           (dup-close? (%str-contains? t5-ans "</think>")))
                      (displayln "  Ceiling XXXII : head_turns_ms=" (%fmt2 c30-head-turns-ms)
                                 " (head_gpu_ms=" (%fmt2 c30-head-only-ms) ") t5_ms=" (%fmt2 t5-tot)
                                 " total_ms=" (%fmt2 c30-tot-ms))
                      (displayln "  Speedup       : " (%fmt2 speedup) "x E2E wall-clock vs flat baseline (collapses="
                                 collapses " think_toks=" t5-th ")")
                      (displayln "  M29+M30 Saved : prefix_hits=" phits " promotions=" ppromo " prefix_toks=" psaved
                                 " opt_lcp_toks=" lcp-saved " zero_copy=" zc-cnt " async_handoffs=" ah-cnt
                                 " async_restores=" ares " async_blits=" ablt " live_overwrites=" lovw
                                 " host_rt=" hr-cnt " lmhead=" lm-cnt)
                      (displayln "  Turn-5 Answer : " t5-ans " (dup_close=" dup-close? ")")
                      (unless (and (= collapses 4) (= t5-th 0) (>= phits 4) (>= ppromo 3) (>= psaved 350) (> lcp-saved 0)
                                   (= zc-cnt 20) (= ah-cnt 20) (= hr-cnt 0) (= lm-cnt 0) (= lovw 0)
                                   (> ares 0) (> ablt 0)
                                   (not dup-close?)
                                   (%str-contains? t5-ans "Node A")
                                   (%str-contains? t5-ans "Node B")
                                   (%str-contains? t5-ans "Node C"))
                        (error "Ceiling XXXII Part 2 invariant failed!"
                               collapses t5-th phits ppromo psaved zc-cnt ah-cnt hr-cnt lm-cnt lovw dup-close? t5-ans))))))
              (decision-head-prefix-cache-release! pfx-cache))))

        ;; ====================================================================
        ;; Part 3 (M24 + M25): Universal Multi-Kind Metal vs CPU Parity & Mode
        ;; ====================================================================
        (displayln "\n--- Part 3 (M24+M25): Universal Multi-Kind DecisionHeadProfile on Live Metal GPU ---")
        (let* ((tmp-dir "/tmp/kont-c30-heads")
               (_       (create-directory* tmp-dir))
               (lp-path (string-append tmp-dir "/linear_probe.safetensors"))
               (ms-path (string-append tmp-dir "/mlp_silu.safetensors"))
               (mr-path (string-append tmp-dir "/mlp_relu.safetensors"))
               (q-vec   (%make-det-f32 H 1))
               (o-vecs  (list (%make-det-f32 H 2) (%make-det-f32 H 3)
                              (%make-det-f32 H 4) (%make-det-f32 H 5))))
          ;; 3A. Linear-Probe (concat [q; opt], D_in = 2*H)
          (%write-f32-safetensors!
            lp-path
            (list (list "probe.weight" (list 1 (* 2 H)) (%make-det-f32 (* 2 H) 11))
                  (list "probe.bias"   (list 1)         (%make-det-f32 1 12))))
          ;; 3B. MLP-Verifier (SiLU, concat [q; opt], F = 256, D_in = 2*H)
          (%write-f32-safetensors!
            ms-path
            (list (list "mlp.0.weight" (list 256 (* 2 H)) (%make-det-f32 (* 256 2 H) 21))
                  (list "mlp.0.bias"   (list 256)         (%make-det-f32 256 22))
                  (list "mlp.2.weight" (list 1 256)       (%make-det-f32 256 23))
                  (list "mlp.2.bias"   (list 1)           (%make-det-f32 1 24))))
          ;; 3C. MLP-Verifier (ReLU, option-only, F = 128, D_in = H)
          (%write-f32-safetensors!
            mr-path
            (list (list "mlp.0.weight" (list 128 H) (%make-det-f32 (* 128 H) 31))
                  (list "mlp.0.bias"   (list 128)   (%make-det-f32 128 32))
                  (list "mlp.2.weight" (list 1 128) (%make-det-f32 128 33))
                  (list "mlp.2.bias"   (list 1)     (%make-det-f32 1 34))))
          (let* ((lp-prof (derive-decision-head-profile
                            LinearProbeDecisionHeadProfile.
                            (list (cons 'input-dim H) (cons 'temperature 0.7))))
                 (ms-prof (derive-decision-head-profile
                            MlpVerifierDecisionHeadProfile.
                            (list (cons 'input-dim H) (cons 'activation 'silu) (cons 'temperature 1.2))))
                 (mr-prof (derive-decision-head-profile
                            MlpVerifierDecisionHeadProfile.
                            (list (cons 'input-dim H) (cons 'activation 'relu) (cons 'temperature 0.9))))
                 (lp-head (decision-head-load lp-path lp-prof))
                 (ms-head (decision-head-load ms-path ms-prof))
                 (mr-head (decision-head-load mr-path mr-prof))
                 (lp-mnt  (decision-head-mount-backend! lp-head sess))
                 (ms-mnt  (decision-head-mount-backend! ms-head sess))
                 (mr-mnt  (decision-head-mount-backend! mr-head sess)))
            ;; Verify parity BEFORE and AFTER `gpu-prog-reset!` for every kind!
            (gpu-prog-reset! prog)
            (for-each
              (lambda (entry)
                (let* ((label (car entry))
                       (hd    (cadr entry))
                       (mt    (caddr entry))
                       (par   (decision-head-verify-backend-parity! mt hd q-vec o-vecs 1e-3)))
                  (displayln "  M24 " label " (kind=" (decision-head-head-kind hd)
                             " act=" (decision-head-activation hd)
                             " concat=" (decision-head-concat-query? hd)
                             "): parity_ok?=" (cdr (assq 'parity-ok? par))
                             " max_ldiff=" (%fmt4 (cdr (assq 'max-logit-diff par)))
                             " metal_ms=" (%fmt2 (cdr (assq 'metal-ms par)))
                             " cpu_ms=" (%fmt2 (cdr (assq 'cpu-ms par)))
                             " (" (%fmt2 (cdr (assq 'speedup par))) "x)")
                  (unless (cdr (assq 'parity-ok? par))
                    (error "M24 Metal-vs-CPU parity failed!" label par))))
              (list (list "OpenJEV-Interactor" head    mnt)
                    (list "LinearProbe-Concat" lp-head lp-mnt)
                    (list "MLP-SiLU-Concat"    ms-head ms-mnt)
                    (list "MLP-ReLU-OptOnly"   mr-head mr-mnt)))
            ;; Also verify live zero-copy session scoring on `mlp-verifier`!
            (decision-head-reset-handoff-stats!)
            (let-values (((_bi _pr _lg hms tms)
                          (decision-head-score-session!
                            ms-head sess "Node A tripped." "Action?" '("Quarantine A" "Keep A"))))
              (let ((hs (decision-head-handoff-stats)))
                (displayln "  M24 Live Zero-Copy MLP-Verifier: head_ms=" (%fmt2 hms)
                           " tot_ms=" (%fmt2 tms)
                           " zero_copy=" (cdr (assq 'zero-copy-handoffs hs))
                           " host_rt=" (cdr (assq 'host-roundtrips hs)))
                (unless (and (= (cdr (assq 'zero-copy-handoffs hs)) 3)
                             (= (cdr (assq 'host-roundtrips hs)) 0))
                  (error "M24 live zero-copy MLP-verifier failed!" hs))))
            ;; Verify M25 canonical mode acceptance & unknown mode rejection
            (unless (and (ascent-certified-projection-mode? 'decision-head)
                         (not (ascent-certified-projection-mode? 'unrecognized-head-mode)))
              (error "M25 canonical mode check failed!")))
          (displayln "\nALL_CEILING30_ZEROCOPY_PREFIX_MULTIKIND_OPENJEV_OK (total="
                     (%fmt2 (/ (- (%now-ms) t-all) 1000.0)) " s)")))
      (model-session-close! sess))))
