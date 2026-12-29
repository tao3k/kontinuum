#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Charter Bench 2 (ADR-0052 Stage I-A): Coding Agent Compaction, Dynamic Header
;;; Resistance & Tier-3 SHA-256 KV-Cartridge Cold-Restart Hydration
;;;   Anchors real production failure clusters:
;;;     SGLang Discussion #46591, Issues #49550 & #53151; vLLM #51250
;;;
;;; Head-to-head comparison across a 12-turn Coding Agent session:
;;;   - Immutable Stratum-0/1 Repo Spine (6 nodes: policy + arch + 4 core files)
;;;   - Per-turn dynamic `git status` + single-file edit + tool outputs (Stratum 2/3)
;;;   - Two mid-session Context Compactions (Turns 5 & 9 via `compact_tail: #t`)
;;;   - Cold-Restart Tier-3 SHA-256 KV-Cartridge Pin & Hydrate (`kv-disk-pin-cartridge!`
;;;     -> destroy arena -> fresh arena `kv-disk-hydrate-cartridge!`)
;;;   - Measured against Flat Linear Radix Baseline (dynamic `git status` header /
;;;     early compaction invalidating flat linear prefix) on BOTH CPU & Metal.

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime :std/os/pid
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/runtime/residency/features/kv-disk-store/store
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/draft-staging)

(export main)

(def (now-ms) (* (##fl- (time->seconds (current-time)) 0.0) 1000.0))

(def (%repeat-str (s : :string) (n : :fixnum))
  (let lp ((i 0) (acc '()))
    (if (< i n) (lp (+ i 1) (cons s acc)) (apply string-append acc))))

;; Deterministic byte-chunk tokenizer mapping each 4-char window into [2, V-1]
;; so character-identical prefixes produce token-identical & block-identical prefixes.
(def (%str->u32-tokens (s : :string) (V : :fixnum))
  (let* ((len (string-length s))
         (n   (max 1 (quotient (+ len 3) 4)))
         (out (make-u32vector n 2)))
    (let lp ((i 0))
      (when (< i n)
        (let* ((base (* i 4))
               (c0 (if (< base len) (char->integer (string-ref s base)) 0))
               (c1 (if (< (+ base 1) len) (char->integer (string-ref s (+ base 1))) 0))
               (c2 (if (< (+ base 2) len) (char->integer (string-ref s (+ base 2))) 0))
               (c3 (if (< (+ base 3) len) (char->integer (string-ref s (+ base 3))) 0))
               (h  (bitwise-xor (+ (* c0 131) (* c1 17)) (+ (* c2 31) c3))))
          (u32vector-set! out i (+ 2 (modulo h (- V 2)))))
        (lp (+ i 1))))
    out))

(def (%common-prefix-tokens (a : :u32vector) (b : :u32vector))
  (let ((lim (min (u32vector-length a) (u32vector-length b))))
    (let lp ((i 0))
      (if (and (< i lim) (= (u32vector-ref a i) (u32vector-ref b i)))
        (lp (+ i 1))
        i))))

;; Build a realistic Stratum-0/1 immutable Repo Spine (~512 tokens = 64 physical KV blocks at tpb=8).
(def (%build-repo-spine-nodes)
  (let ((chunk-sys  (%repeat-str "RULE: Preserve 0-ULP custody & fail-closed boundaries. " 8))
        (chunk-arch (%repeat-str "ARCH: C4 Stratified Spine + COW Arena + Byte-DFA. " 8))
        (chunk-mod1 (%repeat-str "MOD1: compiler/stratum-graph-kv/core.ss linearize+rebase. " 8))
        (chunk-mod2 (%repeat-str "MOD2: runtime/emmu-kv/features/kv-tiering-projection/graph-kv-serve.ss compaction+telemetry. " 8))
        (chunk-mod3 (%repeat-str "MOD3: runtime/residency/features/kv-disk-store/store.ss sha256-cartridge. " 8))
        (chunk-mod4 (%repeat-str "MOD4: csrc/core/hybrid_ssm.c gdn-cow-snapshot. " 8)))
    (list
      (hash ("id" "spine-sys")  ("version" 1) ("stratum" 0) ("suffix" #t) ("parents" '())             ("payload" chunk-sys))
      (hash ("id" "spine-arch") ("version" 1) ("stratum" 1) ("suffix" #t) ("parents" '("spine-sys"))  ("payload" chunk-arch))
      (hash ("id" "spine-m1")   ("version" 1) ("stratum" 1) ("suffix" #t) ("parents" '("spine-arch")) ("payload" chunk-mod1))
      (hash ("id" "spine-m2")   ("version" 1) ("stratum" 1) ("suffix" #t) ("parents" '("spine-m1"))   ("payload" chunk-mod2))
      (hash ("id" "spine-m3")   ("version" 1) ("stratum" 1) ("suffix" #t) ("parents" '("spine-m2"))   ("payload" chunk-mod3))
      (hash ("id" "spine-m4")   ("version" 1) ("stratum" 1) ("suffix" #t) ("parents" '("spine-m3"))   ("payload" chunk-mod4)))))

(def (%prefill-tokens! eng bctx seq (toks : :u32vector) (start : :fixnum) (end : :fixnum))
  (let lp ((p start))
    (when (< p end)
      (c-kont-batch-reset bctx)
      (c-kont-batch-push-unmasked bctx seq p (u32vector-ref toks p))
      (let ((rc (c-kont-engine-batch-exec eng bctx 1 (if (= p (- end 1)) 1 0))))
        (unless (= rc 1) (error "Prefill step failed" p rc)))
      (lp (+ p 1)))))

(def (%run-bench2-backend (bk : :string))
  (let* ((V 64)
         (tpb 8)
         (n-turns 12)
         (m (c-kont-model-create 2 64 4 2 128 V tpb 2026053))
         (bpb (c-kont-model-kv-block-bytes m))
         (a (emmu-arena-create 512 bpb))
         (eng (c-kont-engine-create bk m a 16 1024))
         (bctx (c-kont-batch-ctx-create m 16 1024))
         (store (create-graph-kv-store))
         (scope (default-kv-scope "1:0:1:16"))
         (spine-nodes (%build-repo-spine-nodes))
         (c4-reused-blks 0)
         (c4-total-blks 0)
         (lin-reused-blks 0)
         (lin-total-blks 0)
         (prev-c4-toks #f)
         (prev-lin-toks #f)
         (last-c4-toks #f)
         (spine-tok-len 0)
         (compaction-events 0)
         (dropped-total 0))
    (unless eng (error "Backend unavailable" bk))

    ;; Run 12 Coding Agent turns:
    ;;   - Every turn updates dynamic `git status` + tool edit payload.
    ;;   - Turns 5 & 9 trigger explicit Context Compaction (`compact_tail: #t`)!
    (let lp ((t 1) (active-turns '()) (prev-turn-id "spine-m4"))
      (when (<= t n-turns)
        (let* ((git-status (string-append "GIT_STATUS_T" (number->string t)
                                          ": modified=runtime/emmu-kv/features/kv-tiering-projection/graph-kv-serve.ss +"
                                          (number->string (* t 13)) "L"))
               (is-compact? (or (= t 5) (= t 9)))
               (turn-id (if is-compact?
                          (string-append "summary-t" (number->string t))
                          (string-append "turn-" (number->string t))))
               (root-id (string-append "root-t" (number->string t)))
               (turn-payload (if is-compact?
                               (string-append "COMPACTED_SUMMARY_T" (number->string t)
                                              ": verified 4-in-1 & spine intact; " git-status)
                               (string-append "TOOL_TURN_" (number->string t)
                                              ": edit+test output; " git-status)))
               (new-nodes
                (if is-compact?
                  (list
                    (hash ("id" turn-id) ("version" 1) ("stratum" 2) ("suffix" #f)
                          ("parents" '("spine-m4")) ("payload" turn-payload))
                    (hash ("id" root-id) ("version" 1) ("stratum" 3) ("suffix" #f)
                          ("parents" (list turn-id "spine-m4")) ("payload" (string-append "TASK_T" (number->string t)))))
                  (list
                    (hash ("id" turn-id) ("version" 1) ("stratum" 2) ("suffix" #f)
                          ("parents" (list prev-turn-id)) ("payload" turn-payload))
                    (hash ("id" root-id) ("version" 1) ("stratum" 3) ("suffix" #f)
                          ("parents" (list turn-id "spine-m4")) ("payload" (string-append "TASK_T" (number->string t)))))))
               (req-nodes (if (= t 1) (append spine-nodes new-nodes) new-nodes))
               (gobj (if is-compact?
                       (hash ("session_id" "coding-agent-b2")
                             ("root_id" root-id)
                             ("compact_tail" #t)
                             ("compact_drop_ids" active-turns)
                             ("nodes" req-nodes))
                       (hash ("session_id" "coding-agent-b2")
                             ("root_id" root-id)
                             ("nodes" req-nodes)))))
          (let-values (((c4-prompt rcpt) (graph-kv-compile-request! store gobj 1 "1:0:1:16" #t '() scope)))
            ;; Flat Linear Baseline places dynamic `git status` / summary header BEFORE static repo context
            ;; (exact failure mode reported in SGLang #46591 & #49550!).
            (let* ((lin-prompt (string-append "[" git-status "]\n" c4-prompt))
                   (c4-toks    (%str->u32-tokens c4-prompt V))
                   (lin-toks   (%str->u32-tokens lin-prompt V))
                   (c4-blks    (quotient (u32vector-length c4-toks) tpb))
                   (lin-blks   (quotient (u32vector-length lin-toks) tpb)))
              (when (= t 1)
                (let ((sp-chars (hash-ref rcpt "spine_char_len" 0)))
                  (set! spine-tok-len (quotient (+ sp-chars 3) 4))))
              (when (> t 1)
                (let* ((c4-hit-toks  (%common-prefix-tokens prev-c4-toks c4-toks))
                       (lin-hit-toks (%common-prefix-tokens prev-lin-toks lin-toks))
                       (c4-hit-b     (quotient c4-hit-toks tpb))
                       (lin-hit-b    (quotient lin-hit-toks tpb)))
                  (set! c4-reused-blks (+ c4-reused-blks c4-hit-b))
                  (set! c4-total-blks  (+ c4-total-blks c4-blks))
                  (set! lin-reused-blks (+ lin-reused-blks lin-hit-b))
                  (set! lin-total-blks  (+ lin-total-blks lin-blks))
                  (unless (eq? (hash-ref rcpt "spine_preserved" #f) #t)
                    (error "C4 Spine was NOT preserved across dynamic turn/compaction!" bk t rcpt))))
              (when is-compact?
                (unless (string=? (hash-ref rcpt "transition_action" "") "tail-compaction")
                  (error "Expected tail-compaction action" t rcpt))
                (set! compaction-events (+ compaction-events 1))
                (set! dropped-total (+ dropped-total (hash-ref rcpt "compacted_dropped_nodes" 0))))
              (set! prev-c4-toks c4-toks)
              (set! prev-lin-toks lin-toks)
              (set! last-c4-toks c4-toks)
              (lp (+ t 1)
                  (if is-compact? (list turn-id root-id) (cons root-id (cons turn-id active-turns)))
                  turn-id))))))

    ;; ── Cold-Restart Tier-3 SHA-256 KV-Cartridge Spine Verification (SGLang #53151) ──
    (let* ((disk-dir (string-append "/tmp/kont-bench2-cartridge-" bk "-" (number->string (getpid))))
           (ds (emmu-disk-store-create disk-dir (* 64 1048576) bpb tpb
                                         (c-kont-model-kv-dtype m)
                                         (c-kont-model-state-kind m) 0))
           (n-full-spine-blks (quotient spine-tok-len tpb))
           (spine-aligned-toks (* n-full-spine-blks tpb))
           (total-toks (u32vector-length last-c4-toks))
           (scope-key "bench2|agent|spine-cartridge"))
      (unless ds (error "Failed to create Tier-3 KV-Cartridge store" disk-dir))
      ;; 1. Cold-prefill full Turn-12 prompt in Arena 1, get 0-ULP reference logits hash & Pin Spine Cartridge!
      (let* ((seq-cold (emmu-seq-create a (+ (quotient total-toks tpb) 4)))
             (t-cold0 (now-ms))
             (_ (%prefill-tokens! eng bctx seq-cold last-c4-toks 0 total-toks))
             (cold-ms (- (now-ms) t-cold0))
             (cold-fnv (c-kont-engine-batch-logits-fnv64 eng 0))
             (cold-tok (c-kont-batch-result-token bctx 0))
             (persisted (fanout-disk-persist-prefix! ds seq-cold last-c4-toks spine-aligned-toks scope-key 4 4)))
        (unless (= persisted n-full-spine-blks)
          (error "Cartridge spine persist block count mismatch" persisted n-full-spine-blks))
        (emmu-seq-release-all! seq-cold)
        ;; 2. Simulate COMPLETE COLD RESTART: destroy Engine + Arena 1, create brand-new Arena 2 + Engine 2!
        (c-kont-engine-destroy eng)
        (emmu-arena-destroy! a)
        (let* ((a2 (emmu-arena-create 512 bpb))
               (eng2 (c-kont-engine-create bk m a2 16 1024))
               (t-hyd0 (now-ms)))
          (let-values (((seq-hyd loaded)
                        (fanout-disk-hydrate-prefix!
                          ds a2 (+ (quotient total-toks tpb) 4) last-c4-toks spine-aligned-toks scope-key 4 4)))
            (unless (and seq-hyd (= loaded n-full-spine-blks))
              (error "Cartridge cold-restart hydration failed" loaded n-full-spine-blks))
            ;; Prefill ONLY the dynamic tail after the hydrated Spine!
            (%prefill-tokens! eng2 bctx seq-hyd last-c4-toks spine-aligned-toks total-toks)
            (let* ((hyd-total-ms (- (now-ms) t-hyd0))
                   (hyd-fnv (c-kont-engine-batch-logits-fnv64 eng2 0))
                   (hyd-tok (c-kont-batch-result-token bctx 0))
                   (corrupt (emmu-disk-store-corrupt-rejects ds))
                   (c4-pct (* 100.0 (/ (exact->inexact c4-reused-blks) (exact->inexact (max 1 c4-total-blks)))))
                   (lin-pct (* 100.0 (/ (exact->inexact lin-reused-blks) (exact->inexact (max 1 lin-total-blks))))))
              (emmu-seq-release-all! seq-hyd)
              (let ((live2 (emmu-arena-live-blocks a2)))
                (emmu-disk-store-destroy! ds)
                (c-kont-batch-ctx-destroy bctx)
                (c-kont-engine-destroy eng2)
                (emmu-arena-destroy! a2)
                (c-kont-model-destroy m)
                ;; Clean up temporary cartridge directory
                (shell-command (string-append "rm -rf " disk-dir))
                (unless (and (= cold-fnv hyd-fnv) (= cold-tok hyd-tok))
                  (error "0-ULP mismatch after Cold-Restart Cartridge Hydration!" bk cold-fnv hyd-fnv cold-tok hyd-tok))
                (unless (= corrupt 0) (error "Unexpected SHA-256 corrupt blocks!" corrupt))
                (unless (= live2 0) (error "Arena leak after Cartridge hydration!" live2))
                (unless (>= c4-pct 85.0) (error "C4 Spine physical KV reuse fell below 85%!" c4-pct))
                (displayln "  [" bk "] turns=" n-turns " compactions=" compaction-events
                           " dropped_tail_nodes=" dropped-total
                           " C4_phys_kv_reuse_pct=" c4-pct "% (" c4-reused-blks "/" c4-total-blks " blks)"
                           " vs Linear_Radix_pct=" lin-pct "% (" lin-reused-blks "/" lin-total-blks " blks)"
                           " cartridge_blks=" loaded "/" n-full-spine-blks
                           " cold_ms=" cold-ms " hyd+tail_ms=" hyd-total-ms
                           " audit0ulp_exact=#t fnv64=" hyd-fnv " corrupt=0 live=0")))))))))

(def (main . _args)
  (displayln "CHARTER BENCH 2 (ADR-0052): CODING AGENT COMPACTION & TIER-3 SHA-256 KV-CARTRIDGE (SGLang #46591/#49550/#53151):")
  (%run-bench2-backend "cpu")
  (%run-bench2-backend "metal")
  (shutdown-default-actor-pool!)
  (displayln "BENCH2_CODING_AGENT_COMPACTION_ALL_OK"))
