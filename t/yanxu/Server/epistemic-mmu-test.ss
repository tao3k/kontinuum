;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout Integration Verification Suite for Epistemic MMU (EMMU)
;;; (`t/yanxu/Server/epistemic-mmu-test.ss`, ADR-0081, REQ-EMMU-1..5, REQ-TRAP-1..5):
;;;   1. Split-Merkle Envelope (`H_spine` 100% invariant on leaf body edit;
;;;      `H_dirty` strictly detects body & child edits; untouched sibling unchanged).
;;;   2. 64B Dual-Plane Disjoint 128B L2 Alignment & P-core Wait-Free Seqlock Read
;;;      (0 Plane-B reads, Weaver `kv_scope -> emmu_domain_tag` tenant isolation).
;;;   3. Verification-Work Shadow Pricing (short verified conclusion outprices
;;;      raw long unverified logs by orders of magnitude).
;;;   4. Verified-Only Phase 4 Symbolic Escape + Deterministic `H_spine` Recall
;;;      + ABA-Free SRFI-226 Virtual Capability Suspend/Resume.
;;;   5. Anti-Trap Circuit Breaker (2 coupled rollbacks latch quarantine and block
;;;      symbolic escape while exact P-core read & DRed baseline remain unaffected).

(import :std/test
        (only-in :clan/poo/object .o .def .@ .call .mix)
        :tao3k/kontinuum/runtime/residency/composable-residency-mesh
        :tao3k/kontinuum/profiles/inference/qwen-moe
        :tao3k/kontinuum/profiles/inference/gemma-family
        :tao3k/kontinuum/profiles/inference/deepseek-mla
        :tao3k/kontinuum/profiles/inference/llama-moe
        :tao3k/kontinuum/profiles/inference/openjev-compact
        :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-mmu/arena
        :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-mmu/cst
        :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-mmu/policy
        :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-mmu/frame
        :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-mmu/coordinator
        :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-mmu/agent-protocol
        :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-mmu/expert-vm)

(export epistemic-mmu-test)

(def epistemic-mmu-test
  (test-suite "Epistemic MMU (EMMU) Dual-Plane C11 + Split-Merkle + Anti-Trap"

    (test-case "REQ-EMMU-1: Split-Merkle H_spine invariant & sibling O(depth) pruning"
      (let* ((dom-a (emmu-domain-from-kv-scope "tenant:alpha/repo:kontinuum"))
             (dom-b (emmu-domain-from-kv-scope "tenant:beta/repo:kontinuum")))
        (check (> dom-a 0) => #t)
        (check (not (= dom-a dom-b)) => #t)
        (let-values (((sp1 dr1) (emmu-split-merkle dom-a "fn solve(x: i32) -> i32" "{ x + 1 }" '()))
                     ((sp2 dr2) (emmu-split-merkle dom-a "fn solve(x: i32) -> i32" "{ x * 2 + 7 }" '()))
                     ((sp-sib dr-sib) (emmu-split-merkle dom-a "fn helper() -> bool" "{ true }" '())))
          ;; Body edit preserves H_spine 100% and strictly mutates H_dirty
          (check (equal? sp1 sp2) => #t)
          (check (equal? dr1 dr2) => #f)
          ;; Parent module container spine stays invariant across child body edit
          (let-values (((mod-sp1 mod-dr1) (emmu-split-merkle dom-a "mod core" "" (list dr1 dr-sib)))
                       ((mod-sp2 mod-dr2) (emmu-split-merkle dom-a "mod core" "" (list dr2 dr-sib))))
            (check (equal? mod-sp1 mod-sp2) => #t)
            (check (equal? mod-dr1 mod-dr2) => #f))
          ;; Cross-tenant KDF salt separates identical signatures
          (let-values (((sp-other _dr-other) (emmu-split-merkle dom-b "fn solve(x: i32) -> i32" "{ x + 1 }" '())))
            (check (equal? sp1 sp-other) => #f)))))

    (test-case "REQ-EMMU-2/4/5: Dual-plane isolation, tenant guard, escape, recall & ABA cap"
      (let* ((arena (emmu-arena-create 32))
             (dom-a (emmu-domain-from-kv-scope "tenant:alpha"))
             (dom-b (emmu-domain-from-kv-scope "tenant:beta"))
             (ghost (u8vector 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16)))
        (try
          (check (emmu-arena-planes-disjoint? arena) => #t)
          (let-values (((sp1 _dr1) (emmu-split-merkle dom-a "fn eval()" "{ 42 }" '())))
            ;; Unpopulated slot fails closed
            (check (emmu-pcore-read arena 0 dom-a) => #f)
            ;; Publish into slot 0
            (let ((gen1 (emmu-publish! arena 0 sp1 ghost dom-a 128 524 +emmu-role-sibling-body+ 1001 7)))
              (check (> gen1 0) => #t)
              ;; Matching Weaver tenant reads cleanly; foreign tenant fails closed
              (let ((snap (emmu-pcore-read arena 0 dom-a)))
                (check (emmu-read-snap? snap) => #t)
                (check (equal? (emmu-read-snap-h-spine snap) sp1) => #t)
                (check (emmu-read-snap-epoch-gen snap) => gen1)
                (check (emmu-read-snap-domain-tag snap) => dom-a)
                (check (emmu-read-snap-token-len snap) => 128)
                (check (emmu-read-snap-max-rho-q16 snap) => 524))
              (check (emmu-pcore-read arena 0 dom-b) => #f)

              ;; Unverified trajectory MUST be blocked from Phase 4 Symbolic Escape
              (check (emmu-symbolic-escape! arena 0 #t 9001) => #f)

              ;; Suspend SRFI-226 virtual capability (0 GPU pointer pinning)
              (let ((cap (emmu-cap-suspend arena 0)))
                (check (emmu-virt-cap? cap) => #t)
                (check (emmu-cap-resume arena cap) => +emmu-phase-liquid+)
                ;; External verifier + IDWR Q_halt -> Symbolic Escape frees Tier-1
                (check (emmu-verify-milestone! arena 0) => #t)
                (check (emmu-symbolic-escape! arena 0 #f 9001) => #f) ; missing IDWR Q_halt blocked
                (check (emmu-symbolic-escape! arena 0 #t 9001) => #t)
                (check (emmu-cap-resume arena cap) => +emmu-phase-symbolic+)
                ;; Wrong spine fails recall; exact H_spine recalls deterministically
                (let-values (((wrong-sp _wd) (emmu-split-merkle dom-a "fn wrong()" "{ 0 }" '())))
                  (check (emmu-deterministic-recall! arena 0 wrong-sp 2001) => #f))
                (check (emmu-deterministic-recall! arena 0 sp1 2001) => #t)
                (check (emmu-cap-resume arena cap) => +emmu-phase-liquid+)

                ;; Authoritative DRed invalidation immediately blocks P-core fast read & old cap
                (check (emmu-dred-invalidate! arena 0 11) => #t)
                (check (emmu-pcore-read arena 0 dom-a) => #f)
                (check (emmu-cap-resume arena cap) => #f)

                ;; Republishing slot 0 advances epoch_gen -> old cap STILL rejected (ABA-free!)
                (let ((gen2 (emmu-publish! arena 0 sp1 ghost dom-a 128 524 +emmu-role-sibling-body+ 3001 8)))
                  (check (> gen2 gen1) => #t)
                  (check (emmu-cap-resume arena cap) => #f)))))
          (finally
            (emmu-arena-close! arena)))))

    (test-case "Verification-Work Shadow Pricing & REQ-TRAP-1 Circuit Breaker"
      (let ((p-conclusion (emmu-shadow-price 64 20000 512 2.0 10.0))
            (p-raw-log    (emmu-shadow-price 4096 0 65536 1.0 10.0)))
        ;; Verified short conclusion outprices huge raw unverified log by >1000x
        (check (> p-conclusion (* 1000.0 p-raw-log)) => #t))
      (let* ((arena (emmu-arena-create 8))
             (dom-a (emmu-domain-from-kv-scope "tenant:alpha"))
             (ghost (make-u8vector 16 7)))
        (try
          (let-values (((sp _dr) (emmu-split-merkle dom-a "fn check()" "{ 1 }" '())))
            (check (> (emmu-publish! arena 0 sp ghost dom-a 64 128 +emmu-role-spine+ 501 1) 0) => #t)
            (check (emmu-pricing-sweep! arena 0 64 20000 512 2.0 10.0) => #t)
            (check (emmu-verify-milestone! arena 0) => #t)
            ;; 1st coupled rollback does not yet quarantine
            (check (emmu-record-coupled-rollback! arena) => #f)
            (check (emmu-quarantined? arena) => #f)
            ;; 2nd coupled rollback latches quarantine & blocks Symbolic Escape
            (check (emmu-record-coupled-rollback! arena) => #t)
            (check (emmu-quarantined? arena) => #t)
            (check (emmu-symbolic-escape! arena 0 #t 9999) => #f)
            ;; Exact deterministic baseline P-core read stays 100% operational while quarantined!
            (check (emmu-read-snap? (emmu-pcore-read arena 0 dom-a)) => #t)
            ;; Clean epoch reset lifts quarantine cleanly
            (check (emmu-reset-quarantine! arena) => #t)
            (check (emmu-quarantined? arena) => #f)
            (check (emmu-symbolic-escape! arena 0 #t 9999) => #t))
          (finally
            (emmu-arena-close! arena)))))

    (test-case "Closed-Loop IDWR <-> EMMU Governor, Shadow-Pricing Victim & Rollback Recovery"
      (let* ((arena (emmu-arena-create 16))
             (dom   (emmu-domain-from-kv-scope "tenant:alpha/repo:qwen4"))
             (ghost (make-u8vector 16 9)))
        (try
          (let-values (((sp0 _d0) (emmu-split-merkle dom "fn root_cause()" "{ proven }" '()))
                       ((sp1 _d1) (emmu-split-merkle dom "raw_log_0" "{ verbose trace }" '())))
            (check (> (emmu-publish! arena 0 sp0 ghost dom 64 128 +emmu-role-spine+ 10 1) 0) => #t)
            (check (> (emmu-publish! arena 1 sp1 ghost dom 4096 2048 +emmu-role-tail+ 11 1) 0) => #t)
            ;; Shadow pricing MUST pick raw verbose log (slot 1) as eviction victim over verified conclusion (slot 0)
            (let-values (((victim vprice)
                          (emmu-select-eviction-victim!
                           arena
                           (list (list 0 64 25000 512 2.0)
                                 (list 1 4096 0 65536 1.0)))))
              (check victim => 1)
              (check (> vprice 0.0) => #t))
            ;; Unilateral degradability: IDWR off (#f) leaves slot 0 untouched in Tier-1
            (check (emmu-apply-idwr-halt-escape! arena 0 #f #t #t 7001) => #f)
            ;; Unverified milestone (#f) rejected fail-closed
            (check (emmu-apply-idwr-halt-escape! arena 0 #t #t #f 7001) => #f)
            ;; Full verified + IDWR Q_halt + zero lattice gain fires Phase 4 Symbolic Escape
            (check (emmu-apply-idwr-halt-escape! arena 0 #t #t #t 7001) => #t)
            ;; 1st coupled rollback recalls deterministically without latching quarantine yet
            (let-values (((q1 r1) (emmu-handle-coupled-rollback-recall! arena 0 sp0 101)))
              (check q1 => #f)
              (check r1 => #t))
            ;; Escape again, then 2nd coupled rollback trips quarantine latch + recalls onto exact baseline!
            (check (emmu-apply-idwr-halt-escape! arena 0 #t #t #t 7002) => #t)
            (let-values (((q2 r2) (emmu-handle-coupled-rollback-recall! arena 0 sp0 102)))
              (check q2 => #t)
              (check r2 => #t))
            ;; Quarantined: further Symbolic Escape blocked while exact P-core read succeeds!
            (check (emmu-apply-idwr-halt-escape! arena 0 #t #t #t 7003) => #f)
            (check (emmu-read-snap? (emmu-pcore-read arena 0 dom)) => #t))
          (finally
            (emmu-arena-close! arena)))))

    (test-case "End-to-End 20-Turn Codebase Ablation (EMMU vs 1D Prefix) & Plain-Text Zero-Regression"
      (let* ((dom (emmu-domain-from-kv-scope "tenant:alpha/repo:qwen4-refactor"))
             ;; Build 16 modules x 4 functions = 64 functions (~33,024 tokens total)
             (make-fn (lambda (mi fi)
                        (emmu-cst-make-node dom
                                            (string-append "m" (number->string mi) ".f" (number->string fi))
                                            +emmu-role-sibling-body+
                                            (string-append "fn m" (number->string mi) "_f" (number->string fi) "(x: i32) -> i32")
                                            (string-append "{ body_init_" (number->string mi) "_" (number->string fi) " }")
                                            32 448 '())))
             (make-mod (lambda (mi)
                         (emmu-cst-make-node dom
                                             (string-append "mod-" (number->string mi))
                                             +emmu-role-scope-hdr+
                                             (string-append "module mod_" (number->string mi))
                                             ""
                                             128 0
                                             (list (make-fn mi 0) (make-fn mi 1) (make-fn mi 2) (make-fn mi 3)))))
             (mods (let loop ((i 0) (acc '()))
                     (if (= i 16) (reverse acc) (loop (+ i 1) (cons (make-mod i) acc)))))
             (root0 (emmu-cst-make-node dom "repo-root" +emmu-role-spine+ "repo qwen4-agent" "" 256 0 mods)))
        ;; 20 multi-turn leaf function-body edits across the repo (front, middle, back)
        (let ((t0 (time->seconds (current-time))))
          (let loop ((turn 0) (cur root0) (sum-emmu 0) (sum-1d 0) (sum-spines 0) (sum-pruned 0))
            (if (= turn 20)
              (let* ((elapsed-ms (* 1000.0 (- (time->seconds (current-time)) t0)))
                     (reduction-pct (* 100.0 (/ (exact->inexact (- sum-1d sum-emmu))
                                                (exact->inexact sum-1d)))))
                (displayln "EMMU_E2E_ABLATION_20T: total_toks=" (emmu-cst-total-tokens cur)
                           " emmu_recomp=" sum-emmu
                           " prefix1d_recomp=" sum-1d
                           " prefill_saved_pct=" reduction-pct
                           " spine_hits=" sum-spines
                           " pruned_subtrees=" sum-pruned
                           " ctrl_20t_ms=" elapsed-ms)
                ;; REQ-TRAP-3: E2E prefill token savings MUST vastly exceed 10% (actual > 95%!)
                (check (> reduction-pct 95.0) => #t)
                (check (= sum-emmu (* 20 448)) => #t)
                ;; Control-plane 20-turn SHA-256 + CST diff cost MUST stay well under 250 ms total
                (check (< elapsed-ms 250.0) => #t))
              (let* ((mi (modulo (* turn 3) 16))
                     (fi (modulo turn 4))
                     (nxt (emmu-cst-edit-child dom cur (list mi fi)
                                               (string-append "{ edited_turn_" (number->string turn) " }")
                                               448))
                     (plan (emmu-cst-diff-and-plan cur nxt)))
                (check (emmu-diff-plan-emmu-recompute-tokens plan) => 448)
                (check (>= (emmu-diff-plan-spine-hits plan) 3) => #t)
                (loop (+ turn 1) nxt
                      (+ sum-emmu (emmu-diff-plan-emmu-recompute-tokens plan))
                      (+ sum-1d (emmu-diff-plan-prefix1d-recompute-tokens plan))
                      (+ sum-spines (emmu-diff-plan-spine-hits plan))
                      (+ sum-pruned (emmu-diff-plan-pruned-subtrees plan)))))))
        ;; REQ-TRAP-3: Unstructured plain-text fallback MUST achieve 0% extra token recompute vs 1D
        (let* ((chunks-a (let loop ((i 0) (acc '()))
                           (if (= i 31) (reverse acc)
                               (loop (+ i 1) (cons (string-append "raw-log-chunk-" (number->string i)) acc)))))
               (chunks-b (append chunks-a (list "raw-log-chunk-31-appended")))
               (pt-a (emmu-cst-from-plain-text dom chunks-a 512))
               (pt-b (emmu-cst-from-plain-text dom chunks-b 512))
               (pt-plan (emmu-cst-diff-and-plan pt-a pt-b)))
          (check (emmu-diff-plan-emmu-recompute-tokens pt-plan) => 512)
          (check (emmu-diff-plan-prefix1d-recompute-tokens pt-plan) => 512))))

    (test-case "Universal POO EmmuPolicy Projection Across ALL 5 Model Families (0 Lines of C)"
      (let ((p-qwen4  (emmu-project-model-policy Qwen4MoeModelProfile.))
            (p-gemmaM (emmu-project-model-policy Gemma4Moe26BModelProfile.))
            (p-gemmaD (emmu-project-model-policy Gemma4Dense31BModelProfile.))
            (p-dsv3   (emmu-project-model-policy DeepSeekV3ModelProfile.))
            (p-llama4 (emmu-project-model-policy Llama4MoeModelProfile.))
            (p-jev4b  (emmu-project-model-policy OpenJev4bDecisionProfile.)))
        ;; Hybrid GDN + Attention (Qwen4-35B-A3B & OpenJev-4B) -> Stratified CoW GDN + conv1d guard
        (check (emmu-model-policy-payload-mode p-qwen4) => 'hybrid-gdn-plus-attn)
        (check (emmu-model-policy-gdn-stratified-cow? p-qwen4) => #t)
        (check (emmu-model-policy-conv1d-seam-guard? p-qwen4) => #t)
        (check (emmu-model-policy-global-layer-count p-qwen4) => 10)
        (check (emmu-model-policy-elided-layer-count p-qwen4) => 30)
        (check (emmu-model-policy-super32-head-dim p-qwen4) => 256)
        (check (emmu-model-policy-super32-sink-blocks p-qwen4) => 4)
        (check (emmu-model-policy-super32-local-blocks p-qwen4) => 32)
        (check (emmu-model-policy-tier3-kv-retain-bps p-qwen4) => 2500)
        (check (< (emmu-model-policy-est-emmu-scope-bytes p-qwen4)
                  (quotient (emmu-model-policy-raw-scope-bytes p-qwen4) 4)) => #t)
        (check (emmu-model-policy-dual-plane-64b? p-jev4b) => #t)
        ;; DeepSeek-V3 MLA -> Zero-RoPE latent CoW (0 GDN layers, 100% exact block-diag)
        (check (emmu-model-policy-payload-mode p-dsv3) => 'mla-latent-zero-rope)
        (check (emmu-model-policy-gdn-stratified-cow? p-dsv3) => #f)
        (check (emmu-model-policy-block-diag-exact-100%? p-dsv3) => #t)
        ;; Gemma-4 (MoE 26B & Dense 31B) -> Sliding-1024 + Global-every-6 + K=V => 91.67% Tier-3 KV elided + Super32 d=512!
        (for-each
         (lambda (p exp-g exp-e)
           (check (emmu-model-policy-payload-mode p) => 'sliding-global-kv-block-diag)
           (check (emmu-model-policy-global-layer-count p) => exp-g)
           (check (emmu-model-policy-elided-layer-count p) => exp-e)
           (check (emmu-model-policy-k-eq-v-halving? p) => #t)
           (check (emmu-model-policy-tier3-kv-retain-bps p) => 833)
           (check (emmu-model-policy-super32-head-dim p) => 512)
           (check (emmu-model-policy-super32-local-blocks p) => 32)
           (check (emmu-model-policy-gdn-stratified-cow? p) => #f)
           (check (emmu-model-policy-block-diag-exact-100%? p) => #t)
           (check (emmu-model-policy-dual-plane-64b? p) => #t))
         (list p-gemmaM p-gemmaD) '(5 10) '(25 50))
        ;; Llama-4-MoE -> Pure Attention 100% 0-ULP block-diagonal
        (check (emmu-model-policy-payload-mode p-llama4) => 'pure-attn-block-diag)
        (check (emmu-model-policy-block-diag-exact-100%? p-llama4) => #t)
        ;; REQ-EMMU-14: Zero-C POO prototype inheritance & profile-slot dynamic extension!
        (let* ((custom-proto (.o (:: @ EmmuSlidingGlobalKvPolicy.)
                                 super32-sink-blocks: 8))
               (custom-g4    (.o (:: @ Gemma4Moe26BModelProfile.)
                                 sliding-window: 2048
                                 emmu-policy: custom-proto))
               (p-custom     (emmu-project-model-policy custom-g4)))
          (check (emmu-model-policy-super32-sink-blocks p-custom) => 8)
          (check (emmu-model-policy-super32-local-blocks p-custom) => 64)
          (check (emmu-model-policy-super32-head-dim p-custom) => 512)
          (check (emmu-model-policy-tier3-kv-retain-bps p-custom) => 833))
        ;; Live Super32 d=512 Gemma-4 Global Attention NEON prune via POO auto-sized coordinator!
        (let* ((g4-path "/tmp/kont-emmu-gemma4-d512.pack")
               (dom-g4  (emmu-domain-from-kv-scope "tenant:alpha/gemma4-d512"))
               (coord   (emmu-coordinator-create-for-profile
                         Gemma4Moe26BModelProfile. 16 g4-path 32 64 (* 1024 1024) 64)))
          (try
            (check (emmu-super32-slab-head-dim (emmu-coordinator-super32 coord)) => 512)
            (let ((s32 (emmu-coordinator-super32 coord))
                  (q   (make-f32vector 512 0.15))
                  (hk  (make-f32vector (* 16 512) 0.4))
                  (ck  (make-f32vector (* 16 512) -0.35)))
              (do ((b 0 (+ b 1))) ((= b 64))
                (emmu-super32-build-block! s32 b (if (= (modulo b 16) 0) hk ck) 16 dom-g4 0))
              (let-values (((idx-n st-n) (emmu-super32-prune-neon s32 q 64 dom-g4 4 32 10.0))
                           ((idx-s st-s) (emmu-super32-prune-scalar s32 q 64 dom-g4 4 32 10.0)))
                (check st-n => st-s)
                (check (> (emmu-super32-prune-stats-n-pruned st-n) 20) => #t)))
            (finally
              (emmu-coordinator-close! coord)
              (when (file-exists? g4-path) (delete-file g4-path)))))))

    (test-case "EMMU Stratified CoW GDN Plan, NEON Ghost Scan & Zero-Retok BPE Cache"
      ;; 1. Live 2,304-head stratified GDN plan via C11 FFI
      (let ((rhos (make-u32vector 2304 0))
            (dels (make-u32vector 2304 100)))
        (do ((i 0 (+ i 1))) ((= i 2304))
          (cond
           ((< i 1419) (u32vector-set! rhos i 2))
           ((< i 1517) (u32vector-set! rhos i 30))
           (else
            (u32vector-set! rhos i 750)
            (when (= (modulo (- i 1517) 2) 0)
              (u32vector-set! dels i 2)))))
        (let ((sum (emmu-plan-gdn-strat rhos dels 512 #t)))
          (check (emmu-strat-summary-n-heads sum) => 2304)
          (check (emmu-strat-summary-n-fast-elided sum) => 1419)
          (check (emmu-strat-summary-n-cow-parent sum) => 394)
          (check (emmu-strat-summary-n-slow-fp16 sum) => 393)
          ;; > 5.1x compression verified live through FFI
          (check (> (/ (exact->inexact (emmu-strat-summary-raw-fp16-bytes sum))
                       (exact->inexact (emmu-strat-summary-compressed-bytes sum)))
                    5.1) => #t)))
      ;; 2. Live ARM64 NEON vs Scalar 128-bit Ghost-Resonance Scan over 1024 Plane-A slots
      (let* ((arena (emmu-arena-create 1024))
             (dom-a (emmu-domain-from-kv-scope "tenant:alpha"))
             (dom-b (emmu-domain-from-kv-scope "tenant:beta"))
             (qsig  (u8vector #xA5 #xB4 #xC3 #xD2 #xE1 #xF0 #x12 #x34 #x56 #x78 #x9A #xBC #xDE #xF1 #x23 #x45))
             (sp    (make-u8vector 32 1)))
        (try
          (do ((s 0 (+ s 1))) ((= s 1024))
            (let ((gh (make-u8vector 16 (modulo (* (+ s 1) 37) 256)))
                  (dom (if (= s 300) dom-b dom-a)))
              (when (or (= s 300) (= s 700))
                (subu8vector-move! qsig 0 16 gh 0))
              (when (= s 512)
                (subu8vector-move! qsig 0 16 gh 0)
                (u8vector-set! gh 0 (bitwise-xor (u8vector-ref gh 0) #x07))) ; hamming = 3
              (emmu-publish! arena s sp gh dom 128 524 +emmu-role-spine+ s 1)))
          (emmu-dred-invalidate! arena 700 42) ; slot 700 DRed-dead, slot 300 foreign tenant!
          (let ((hn (emmu-ghost-scan-neon arena qsig dom-a 32))
                (hs (emmu-ghost-scan-scalar arena qsig dom-a 32)))
            (check (emmu-ghost-hit-found? hn) => #t)
            (check (emmu-ghost-hit-slot-idx hn) => 512)
            (check (emmu-ghost-hit-hamming hn) => 3)
            (check hn => hs))
          (finally
            (emmu-arena-close! arena))))
      ;; 3. Split-Merkle Zero-Retokenization BPE Span Cache (20 turns)
      (let* ((dom   (emmu-domain-from-kv-scope "tenant:alpha/tok-cache"))
             (cache (emmu-cst-make-tok-cache))
             (enc   (lambda (_sig _body ntoks) (make-u32vector ntoks 7)))
             (mods  (let loop ((i 0) (acc '()))
                      (if (= i 16) (reverse acc)
                          (loop (+ i 1)
                                (cons (emmu-cst-make-node
                                       dom (string-append "m" (number->string i)) +emmu-role-scope-hdr+
                                       (string-append "mod " (number->string i)) "" 64 0
                                       (list (emmu-cst-make-node dom "f0" +emmu-role-sibling-body+
                                                                 (string-append "fn f0_" (number->string i))
                                                                 (string-append "b0_" (number->string i)) 32 448 '())
                                             (emmu-cst-make-node dom "f1" +emmu-role-sibling-body+
                                                                 (string-append "fn f1_" (number->string i))
                                                                 (string-append "b1_" (number->string i)) 32 448 '())))
                                      acc)))))
             (r0 (emmu-cst-make-node dom "root" +emmu-role-spine+ "repo" "" 128 0 mods)))
        ;; Warm turn 0 encodes full tree (all 32 leaf bodies unique)
        (let-values (((tot0 st0) (emmu-cst-tokenize-incremental! cache r0 enc)))
          (check tot0 => (emmu-cst-total-tokens r0))
          (check (emmu-tok-cache-stats-tokens-encoded st0) => tot0))
        ;; Turn 1 edits 1 leaf -> ONLY that 1 leaf (480 toks) + its path headers are re-tokenized (>96% BPE work skipped!)
        (let ((r1 (emmu-cst-edit-child dom r0 '(5 1) "b1-edited" 448)))
          (let-values (((tot1 st1) (emmu-cst-tokenize-incremental! cache r1 enc)))
            (let* ((reused (emmu-tok-cache-stats-tokens-reused st1))
                   (enc1   (emmu-tok-cache-stats-tokens-encoded st1))
                   (skip%  (* 100.0 (/ (exact->inexact reused) (exact->inexact tot1)))))
              (displayln "EMMU_ZERO_RETOK: total_toks=" tot1
                         " re_encoded=" enc1 " reused=" reused " bpe_skipped_pct=" skip%)
              (check tot1 => (emmu-cst-total-tokens r1))
              (check (<= enc1 672) => #t)
              (check (> skip% 95.0) => #t)))))

    (test-case "REQ-EMMU-8/9: Tier-3 Zero-Copy mmap Epistemic Cartridge & ARM64 NEON Codec"
      (let* ((dom-a (emmu-domain-from-kv-scope "tenant:alpha/cart"))
             (dom-b (emmu-domain-from-kv-scope "tenant:beta/cart"))
             (nh 16)
             (he 256)
             (ce 64)
             (sp  (make-u8vector 32 #x3A))
             (psp (make-u8vector 32 #x5C))
             (bad-psp (make-u8vector 32 #x5D))
             (gh  (make-u8vector 16 #x9E))
             (rhos   (make-u32vector nh 800))
             (deltas (make-u32vector nh 100))
             (src    (make-f32vector (* nh he) 0.0))
             (parent (make-f32vector (* nh he) 0.0))
             (dst    (make-f32vector (* nh he) 0.0))
             (seam   (make-f32vector ce 0.0))
             (seam-o (make-f32vector ce 0.0))
             (cpath  "/tmp/kont-emmu-fanout-cart-test.kemmu"))
        (do ((h 0 (+ h 1))) ((= h nh))
          (cond ((< h 8)  (u32vector-set! rhos h 2)   (u32vector-set! deltas h 50))
                ((< h 10) (u32vector-set! rhos h 25)  (u32vector-set! deltas h 50))
                ((< h 13) (u32vector-set! rhos h 820) (u32vector-set! deltas h 2))
                (else     (u32vector-set! rhos h 820) (u32vector-set! deltas h 120))))
        (let-values (((tiers _plan-sum) (emmu-plan-gdn-strat rhos deltas 512 #t)))
        (do ((i 0 (+ i 1))) ((= i (* nh he)))
          (let ((v (* 0.5 (sin (* 0.03 i)))))
            (f32vector-set! src i v)
            (f32vector-set! parent i v)))
        (do ((i 0 (+ i 1))) ((= i ce))
          (f32vector-set! seam i (* 0.25 (cos (* 0.1 i)))))
        (when (file-exists? cpath) (delete-file cpath))
        (try
          (check (> (emmu-crc32c sp) 0) => #t)
          (let ((st (emmu-cart-save! cpath dom-a sp psp gh tiers src nh he seam)))
            (check (emmu-cart-stats? st) => #t)
            (check (emmu-cart-stats-n-heads st) => nh)
            (check (emmu-cart-stats-cow-head-count st) => 3)
            ;; Write-once immutability rejects in-place overwrite
            (check (emmu-cart-save! cpath dom-a sp psp gh tiers src nh he seam) => #f)
            ;; Cross-tenant and CoW parent-hash mismatch fail closed
            (check (emmu-cart-restore! cpath dom-b sp psp parent dst nh he seam-o) => #f)
            (check (emmu-cart-restore! cpath dom-a sp bad-psp parent dst nh he seam-o) => #f)
            ;; Valid zero-copy mmap restore preserves conv1d seam & slow FP16 / CoW heads
            (let ((rst (emmu-cart-restore! cpath dom-a sp psp parent dst nh he seam-o)))
              (check (emmu-cart-stats? rst) => #t)
              (check (emmu-cart-stats-payload-crc32c rst) => (emmu-cart-stats-payload-crc32c st))
              (check (< (abs (- (f32vector-ref seam 17) (f32vector-ref seam-o 17))) 1e-6) => #t)
              ;; CoW parent head (h=10) is exact 0-ULP copy from parent
              (check (= (f32vector-ref dst (* 10 he)) (f32vector-ref parent (* 10 he))) => #t)
              ;; Slow FP16 head (h=14) matches within FP16 precision
              (check (< (abs (- (f32vector-ref dst (+ (* 14 he) 7))
                                (f32vector-ref src (+ (* 14 he) 7)))) 1e-3) => #t)))
          (finally
            (when (file-exists? cpath) (delete-file cpath)))))))

    (test-case "REQ-EMMU-10/11: Columnar Super32 NEON Pruner & Canonical 6-Field 3-Repo Frame"
      ;; 1. Super32 512-block (32K-tok) NEON vs Scalar bit-exact prune + tenant/DRed/sink/local guards
      (let* ((nb 512) (d 128) (nt 16)
             (dom-a (emmu-domain-from-kv-scope "tenant:alpha/s32"))
             (dom-b (emmu-domain-from-kv-scope "tenant:beta/s32"))
             (slab  (emmu-super32-create nb d))
             (q     (make-f32vector d 0.25))
             (hot-k (make-f32vector (* nt d) 0.5))
             (cld-k (make-f32vector (* nt d) -0.4)))
        (try
          (do ((b 0 (+ b 1))) ((= b nb))
            (let ((keys (if (= (modulo b 25) 0) hot-k cld-k))
                  (dom  (if (= b 100) dom-b dom-a))
                  (sv   (if (= b 200) 2 0))) ; block 100 foreign, block 200 DRed-dead
              (emmu-super32-build-block! slab b keys nt dom sv)))
          ;; Hot dot = 128 * 0.25 * 0.5 = 16.0; Cold dot = 128 * 0.25 * -0.4 = -12.8; thresh = 6.79
          (let-values (((idx-n st-n) (emmu-super32-prune-neon slab q nb dom-a 4 32 6.79))
                       ((idx-s st-s) (emmu-super32-prune-scalar slab q nb dom-a 4 32 6.79)))
            (check st-n => st-s)
            (check (emmu-super32-prune-stats-n-eligible st-n) => (- nb 2))
            (check (emmu-super32-prune-stats-n-sink-or-local-kept st-n) => 36)
            (check (> (emmu-super32-prune-stats-n-pruned st-n) 440) => #t)
            (let ((nk (emmu-super32-prune-stats-n-kept st-n)))
              ;; Verify NEON == Scalar bit-exact and neither block 100 nor 200 leaked
              (do ((i 0 (+ i 1))) ((= i nk))
                (let ((b (u32vector-ref idx-n i)))
                  (check b => (u32vector-ref idx-s i))
                  (check (not (= b 100)) => #t)
                  (check (not (= b 200)) => #t)))))
          (finally
            (emmu-super32-close! slab))))
      ;; 2. Canonical 6-Field 3-Repo Frame S-expr round-trip & fail-closed validation
      (let* ((dom (emmu-domain-from-kv-scope "tenant:alpha/frame"))
             (sp  (make-u8vector 32 #x11))
             (dr  (make-u8vector 32 #x22))
             (f   (make-emmu-interop-frame sp dr +emmu-role-scope-hdr+ '((0 . 64) (64 . 192)) 450000 dom))
             (sx  (emmu-frame->sexp f))
             (f2  (sexp->emmu-frame sx)))
        (check (emmu-frame-valid? f) => #t)
        (check f2 => f)
        ;; Zero tenant, invalid role, and overlapping spans MUST fail closed!
        (check (emmu-frame-valid? (make-emmu-interop-frame sp dr 1 '((0 . 10)) 100 0)) => #f)
        (check (emmu-frame-valid? (make-emmu-interop-frame sp dr 9 '((0 . 10)) 100 dom)) => #f)
        (check (emmu-frame-valid? (make-emmu-interop-frame sp dr 1 '((0 . 50) (40 . 80)) 100 dom)) => #f)))

    (test-case "REQ-EMMU-12/13: Single-mmap Pack-Store Dedup, DRed Compaction & Unified Coordinator"
      (let* ((ppath  "/tmp/kont-emmu-pack-test.pack")
             (dom-a  (emmu-domain-from-kv-scope "tenant:alpha/pack"))
             (dom-b  (emmu-domain-from-kv-scope "tenant:beta/pack"))
             (nh     16) (he 256) (ce 32)
             (sp1    (make-u8vector 32 #x31))
             (sp2    (make-u8vector 32 #x32))
             (sp3    (make-u8vector 32 #x33))
             (dr1    (make-u8vector 32 #x41))
             (gh     (make-u8vector 16 #x55))
             (tiers  (make-u8vector nh 4)) ;; SLOW_FP16
             (h1     (make-f32vector (* nh he) 0.0))
             (h2     (make-f32vector (* nh he) 0.0))
             (out-h  (make-f32vector (* nh he) 0.0))
             (seam   (make-f32vector ce 0.0))
             (out-s  (make-f32vector ce 0.0)))
        ;; Initialize 16 heads; branch 2 shares 14 identical heads with branch 1
        (do ((i 0 (+ i 1))) ((= i (* nh he)))
          (let ((v (* 0.35 (sin (* 0.05 i)))))
            (f32vector-set! h1 i v)
            (f32vector-set! h2 i v)))
        (do ((i 0 (+ i 1))) ((= i (* 2 he)))
          (f32vector-set! h2 i (* 0.45 (cos (* 0.07 i)))))
        (do ((i 0 (+ i 1))) ((= i ce))
          (f32vector-set! seam i (* 0.2 (+ 1 i))))
        (when (file-exists? ppath) (delete-file ppath))
        (let ((coord (emmu-coordinator-create Qwen4MoeModelProfile. 32 ppath 64 256 (* 4 1024 1024) 64 128)))
          (try
            (let* ((ps (emmu-coordinator-packstore coord))
                   (f1 (make-emmu-interop-frame sp1 dr1 +emmu-role-scope-hdr+ '((0 . 64)) 320000 dom-a))
                   (f2 (make-emmu-interop-frame sp2 dr1 +emmu-role-scope-hdr+ '((0 . 64)) 320000 dom-a))
                   (fb (make-emmu-interop-frame sp3 dr1 +emmu-role-scope-hdr+ '((0 . 64)) 320000 dom-b))
                   (r1 (emmu-coordinator-admit-and-checkpoint! coord f1 0 gh #f tiers h1 nh he seam 1024 65000))
                   (r2 (emmu-coordinator-admit-and-checkpoint! coord f2 1 gh #f tiers h2 nh he seam 1024 65000))
                   ;; Write-once duplicate live key MUST fail closed
                   (r1-dup (emmu-coordinator-admit-and-checkpoint! coord f1 2 gh #f tiers h1 nh he seam 1024 65000))
                   ;; Foreign tenant with identical payload MUST NOT reuse tenant-A blobs (0 dedup hits)
                   (rb (emmu-coordinator-admit-and-checkpoint! coord fb 3 gh #f tiers h1 nh he seam 1024 65000)))
              (check (emmu-coord-receipt-admitted? r1) => #t)
              (check (emmu-coord-receipt-admitted? r2) => #t)
              ;; Branch 2 deduplicated 14/16 identical heads within tenant A!
              (check (emmu-pack-stats-dedup-hits (emmu-coord-receipt-pack-stats r2)) => 14)
              (check (> (emmu-pack-stats-dedup-saved-bytes (emmu-coord-receipt-pack-stats r2)) 0) => #t)
              (check (emmu-coord-receipt-admitted? r1-dup) => #f)
              ;; Tenant B had 0 cross-tenant dedup hits
              (check (emmu-coord-receipt-admitted? rb) => #t)
              (check (emmu-pack-stats-dedup-hits (emmu-coord-receipt-pack-stats rb)) => 0)
              ;; Build Super32 blocks and run unified restore-and-prune
              (let ((s32 (emmu-coordinator-super32 coord))
                    (q   (make-f32vector 128 0.25))
                    (hk  (make-f32vector (* 16 128) 0.5))
                    (ck  (make-f32vector (* 16 128) -0.4)))
                (do ((b 0 (+ b 1))) ((= b 64))
                  (emmu-super32-build-block! s32 b (if (= (modulo b 10) 0) hk ck) 16 dom-a 0))
                (let ((rr (emmu-coordinator-restore-and-prune coord f2 #f #f out-h nh he out-s q 64 4 8 6.79)))
                  (check (emmu-coord-receipt-admitted? rr) => #t)
                  (check (emmu-pack-stats-restore-syscalls (emmu-coord-receipt-pack-stats rr)) => 0)
                  (check (< (abs (- (f32vector-ref out-s 7) (f32vector-ref seam 7))) 1e-6) => #t)
                  (check (< (abs (- (f32vector-ref out-h (+ (* 5 he) 3))
                                    (f32vector-ref h2 (+ (* 5 he) 3)))) 1e-3) => #t)
                  (check (> (emmu-super32-prune-stats-n-pruned (emmu-coord-receipt-prune-stats rr)) 40) => #t))
                ;; Cross-tenant restore MUST fail closed
                (let ((f-cross (make-emmu-interop-frame sp1 dr1 +emmu-role-scope-hdr+ '((0 . 64)) 100 dom-b)))
                  (check (emmu-coord-receipt-admitted?
                          (emmu-coordinator-restore-and-prune coord f-cross #f #f out-h nh he out-s q 64 4 8 6.79)) => #f))
                ;; DRed retract sp1 -> restore fails closed; compaction drops tombstone & bumps gen
                (check (emmu-pack-dred-retract! ps dom-b sp1) => #f) ;; foreign tenant cannot retract
                (check (emmu-pack-dred-retract! ps dom-a sp1) => #t)
                (check (emmu-coord-receipt-admitted?
                        (emmu-coordinator-restore-and-prune coord f1 #f #f out-h nh he out-s q 64 4 8 6.79)) => #f)
                (let ((cstat (emmu-pack-compact! ps)))
                  (check (emmu-pack-stats? cstat) => #t)
                  (check (emmu-pack-stats-generation cstat) => 2)
                  (check (emmu-pack-stats-live-entries cstat) => 2)
                  (check (emmu-pack-stats-retracted-entries cstat) => 0))
                ;; Live sp2 still restores cleanly after compaction!
                (check (emmu-coord-receipt-admitted?
                        (emmu-coordinator-restore-and-prune coord f2 #f #f out-h nh he out-s q 64 4 8 6.79)) => #t)
                ;; Anti-Trap quarantine MUST block coordinator admission fail-closed
                (emmu-record-coupled-rollback! (emmu-coordinator-arena coord))
                (emmu-record-coupled-rollback! (emmu-coordinator-arena coord))
                (check (emmu-coord-receipt-reason
                        (emmu-coordinator-restore-and-prune coord f2 #f #f out-h nh he out-s q 64 4 8 6.79))
                       => 'firewall-quarantined)))
            (finally
              (emmu-coordinator-close! coord)
              (when (file-exists? ppath) (delete-file ppath)))))))

    (test-case "REQ-EMMU-15/16: >=1200 task-tok/s Escape-Velocity Engine & Marlin Agent Protocol"
      (let* ((q4-path "/tmp/kont-emmu-esc-qwen4.pack")
             (g4-path "/tmp/kont-emmu-esc-gemma4.pack")
             (dom     (emmu-domain-from-kv-scope "tenant:alpha/marlin-agent"))
             (sp      (make-u8vector 32 #x71))
             (dr      (make-u8vector 32 #x72))
             (gh      (make-u8vector 16 #x73))
             (fr      (make-emmu-interop-frame sp dr +emmu-role-scope-hdr+ '((0 . 128)) 500000 dom))
             (bud-q4  (make-emmu-escape-budget 12 #t #t 1200.0))
             (bud-g4  (make-emmu-escape-budget 16 #t #t 1200.0))
             (req-q4  (make-emmu-agent-request +emmu-agent-protocol-version+ "marlin-req-qwen4-001"
                                               'qwen4-35b-a3b-moe 'sse 'cognitive-fast fr bud-q4))
             (req-g4  (make-emmu-agent-request +emmu-agent-protocol-version+ "marlin-req-gemma4-001"
                                               'gemma4-26b-a4b-moe 'websocket 'cognitive-fast fr bud-g4)))
        ;; 1. Protocol S-expr round-trip & fail-closed ingress validation
        (check (emmu-agent-request-valid? req-q4) => #t)
        (check (sexp->emmu-agent-request (emmu-agent-request->sexp req-q4)) => req-q4)
        (check (emmu-agent-request-valid?
                (make-emmu-agent-request "wrong.version" "id-1" 'qwen4-35b-a3b-moe 'sse 'cognitive-fast fr bud-q4)) => #f)
        (check (emmu-agent-request-valid?
                (make-emmu-agent-request +emmu-agent-protocol-version+ "bad\nid" 'qwen4-35b-a3b-moe 'sse 'cognitive-fast fr bud-q4)) => #f)
        (check (emmu-agent-request-valid?
                (make-emmu-agent-request +emmu-agent-protocol-version+ "id-2" 'qwen4-35b-a3b-moe 'sse 'cognitive-fast fr
                                         (make-emmu-escape-budget 64 #t #t 1200.0))) => #f)
        ;; 2. Live Qwen4-35B-A3B (d=256) closed-loop >= 1200 effective task-tok/s + quarantine demotion
        (let ((cq4 (emmu-coordinator-create-for-profile Qwen4MoeModelProfile. 32 q4-path 32 64 (* 1024 1024) 64))
              (cg4 (emmu-coordinator-create-for-profile Gemma4Moe26BModelProfile. 32 g4-path 32 64 (* 1024 1024) 64)))
          (try
            (let ((aq4 (emmu-coordinator-arena cq4))
                  (sq4 (emmu-coordinator-super32 cq4))
                  (ag4 (emmu-coordinator-arena cg4))
                  (sg4 (emmu-coordinator-super32 cg4))
                  (q256 (make-f32vector 256 0.20))
                  (hk256 (make-f32vector (* 16 256) 0.5))
                  (ck256 (make-f32vector (* 16 256) -0.4))
                  (q512 (make-f32vector 512 0.15))
                  (hk512 (make-f32vector (* 16 512) 0.4))
                  (ck512 (make-f32vector (* 16 512) -0.35)))
              ;; Publish & verify milestone in both Qwen4 & Gemma-4 arenas
              (emmu-publish! aq4 0 sp gh dom 1024 65000 +emmu-role-scope-hdr+ 0 1)
              (emmu-verify-milestone! aq4 0)
              (emmu-publish! ag4 0 sp gh dom 1024 65000 +emmu-role-scope-hdr+ 0 1)
              (emmu-verify-milestone! ag4 0)
              (do ((b 0 (+ b 1))) ((= b 64))
                (emmu-super32-build-block! sq4 b (if (= (modulo b 16) 0) hk256 ck256) 16 dom 0)
                (emmu-super32-build-block! sg4 b (if (= (modulo b 16) 0) hk512 ck512) 16 dom 0))
              ;; Execute Qwen4-35B-A3B Escape-Velocity turn
              (let* ((resp-q4 (emmu-agent-protocol-handle
                               cq4 req-q4 0 gh q256 64 8.0 1000 560 255 33024 32192 240.0))
                     (tel-q4  (emmu-agent-response-telemetry resp-q4))
                     (js-q4   (emmu-agent-response->json-alist resp-q4)))
                (check (emmu-agent-response-admitted? resp-q4) => #t)
                (check (emmu-agent-response-status resp-q4) => 'ok)
                (check (emmu-agent-response-effective-mode resp-q4) => 'cognitive-fast)
                (check (emmu-escape-telemetry-plane-b-used? tel-q4) => #t)
                (check (emmu-escape-telemetry-plane-a-used? tel-q4) => #t)
                (check (emmu-escape-telemetry-ghost-hit-found? tel-q4) => #t)
                (check (emmu-escape-telemetry-escape-velocity-met? tel-q4) => #t)
                (check (>= (emmu-escape-telemetry-effective-task-tok-s tel-q4) 1200.0) => #t)
                (check (> (emmu-escape-telemetry-s32-pruned-blocks tel-q4) 20) => #t)
                (check (pair? js-q4) => #t)
                (check (emmu-frame-valid? (emmu-agent-response-next-frame resp-q4)) => #t))
              ;; Execute Gemma-4-26B-A4B (d=512) Escape-Velocity turn
              (let* ((resp-g4 (emmu-agent-protocol-handle
                               cg4 req-g4 0 gh q512 64 10.0 1000 612 244 33024 32192 180.0))
                     (tel-g4  (emmu-agent-response-telemetry resp-g4)))
                (check (emmu-agent-response-admitted? resp-g4) => #t)
                (check (emmu-escape-telemetry-escape-velocity-met? tel-g4) => #t)
                (check (>= (emmu-escape-telemetry-effective-task-tok-s tel-g4) 1200.0) => #t))
              ;; Anti-Trap quarantine MUST demote cognitive-fast -> exact-0ulp & disable Plane B!
              (emmu-record-coupled-rollback! aq4)
              (emmu-record-coupled-rollback! aq4)
              (let* ((resp-q (emmu-agent-protocol-handle
                              cq4 req-q4 0 gh q256 64 8.0 1000 560 255 33024 32192 240.0))
                     (tel-q  (emmu-agent-response-telemetry resp-q)))
                (check (emmu-agent-response-effective-mode resp-q) => 'exact-0ulp)
                (check (emmu-escape-telemetry-plane-b-used? tel-q) => #f)
                (check (emmu-escape-telemetry-think-elided-tokens tel-q) => 0)))
            (finally
              (emmu-coordinator-close! cq4)
              (emmu-coordinator-close! cg4)
              (when (file-exists? q4-path) (delete-file q4-path))
              (when (file-exists? g4-path) (delete-file g4-path))))))

    (test-case "REQ-EMMU-17/18: 32GiB Zero-Copy mmap Expert VM Governor & POO Residency Policy"
      ;; 1. Hardware-adaptive POO residency plan for Qwen4-35B & Gemma-4-26B (zero hardcoded RAM)
      (let* ((host-ram (emmu-host-phys-mem-bytes))
             (os-page  (emmu-os-page-bytes))
             (plan-q4  (emmu-plan-host-residency Qwen4MoeModelProfile. host-ram))
             (plan-g4  (emmu-plan-host-residency Gemma4Moe26BModelProfile. host-ram))
             (custom-p (.o (:: @ EmmuMemoryResidencyPolicy.) hot-expert-ratio-pct: 20))
             (plan-q4c (emmu-plan-host-residency Qwen4MoeModelProfile. host-ram custom-p)))
        (check (> host-ram 0) => #t)
        (check (>= os-page 4096) => #t)
        (check (emmu-residency-plan-fits-in-host-ram? plan-q4) => #t)
        (check (emmu-residency-plan-fits-in-host-ram? plan-g4) => #t)
        ;; Qwen4-35B + Gemma-4-26B co-residency fits inside safe host RAM budget!
        (check (<= (+ (emmu-residency-plan-est-total-rss-bytes plan-q4)
                      (emmu-residency-plan-est-total-rss-bytes plan-g4))
                   (emmu-residency-plan-safe-host-budget-bytes plan-q4)) => #t)
        ;; 2-line POO child override scales hot expert budget cleanly
        (check (> (emmu-residency-plan-hot-experts-per-layer plan-q4c)
                  (emmu-residency-plan-hot-experts-per-layer plan-q4)) => #t))
      ;; 2. Live mmap + Plane-B moe_routing_sketch prefetch + QSBR MADV_DONTNEED + mincore()
      (let* ((spath  "/tmp/kont-emmu-vm-test.bin")
             (slab-b (* 64 1024))
             (arena  (emmu-arena-create 16))
             (vm     (emmu-vm-create 16 (* 2 slab-b)))) ; strict budget: max 2 resident experts
        (call-with-output-file spath
          (lambda (p) (write-u8vector (make-u8vector (* 8 slab-b) #x3C) p)))
        (try
          (let* ((sh  (emmu-vm-attach-shard! vm spath))
                 (s0  (emmu-vm-register-slot! vm sh 0 slab-b 0 0 #t))         ; pinned backbone
                 (e1  (emmu-vm-register-slot! vm sh slab-b slab-b 0 1 #f))
                 (e2  (emmu-vm-register-slot! vm sh (* 2 slab-b) slab-b 0 2 #f))
                 (e3  (emmu-vm-register-slot! vm sh (* 3 slab-b) slab-b 0 3 #f)))
            ;; Record Plane-B moe_routing_sketch hits for experts 1 and 2, then prefetch by sketch!
            (check (emmu-vm-record-routing-hit! arena 0 1) => #t)
            (check (emmu-vm-record-routing-hit! arena 0 2) => #t)
            (check (emmu-vm-prefetch-by-sketch! vm arena 0 0 10 10) => 2)
            ;; Fault in e1 & e2, then admit e3 under strict 2-slot budget -> must evict 1 cold expert!
            (check (emmu-vm-admit-slot! vm e1 10 10 #t) => #t)
            (check (emmu-vm-admit-slot! vm e2 10 10 #t) => #t)
            (check (emmu-vm-admit-slot! vm e3 10 10 #t) => #t)
            (let ((st (emmu-vm-get-stats vm)))
              (check (<= (emmu-vm-stats-resident-expert-bytes st) (* 2 slab-b)) => #t)
              (check (>= (emmu-vm-stats-evictions st) 1) => #t)
              (check (= (emmu-vm-stats-pinned-backbone-bytes st) slab-b) => #t))
            ;; Explicit QSBR cold reclaim NEVER touches pinned backbone slot s0!
            (check (> (emmu-vm-reclaim-cold! vm (* 4 slab-b) 20 20) 0) => #t)
            (let ((st2 (emmu-vm-get-stats vm)))
              (check (emmu-vm-stats-resident-expert-bytes st2) => 0)
              (check (= (emmu-vm-stats-pinned-backbone-bytes st2) slab-b) => #t)
              (check (>= (emmu-vm-slot-mincore-bytes vm s0) 0) => #t)))
          (finally
            (emmu-vm-close! vm)
            (emmu-arena-close! arena)
            (when (file-exists? spath) (delete-file spath)))))))
    (test-case "REQ-EMMU-25: Plane-2 Open Composable Residency Mesh & Plane-3 Purity Contract"
      ;; 1. Compose an open 4-stratum mesh (proving zero closed 2/3-tier cardinality lock)
      (let* ((fp16-stratum (.mix (.o name: 'fp16-ultra stratum-id: 2 min-hit-ratio-bps: 5000) StratumSpecProto.))
             (ptq1-stratum (.mix (.o name: 'ptq1-archive stratum-id: 3 min-hit-ratio-bps: 0) StratumSpecProto.))
             (m4 (mesh-register-stratum
                   (mesh-register-stratum ComposedStrataMesh. fp16-stratum)
                   ptq1-stratum)))
        (check (mesh-strata-count m4) => 4)
        (check (mesh-classify-expert m4 50 #t) => +stratum-native-zero-copy+)
        (check (mesh-classify-expert m4 100 #f) => +stratum-compact-q2+)
        ;; 2. Plane-2 -> Plane-3 boundary command contract (accept valid, fail-closed on invalid)
        (let ((cmd (make-plane2-residency-cmd m4 3 2)))
          (check (validate-plane2-command! cmd) => #t))
        (let ((bad-origin (hash ("contract_version" 1) ("plane_origin" 3)
                                ("open_strata_count" 4) ("target_stratum_id" 0)
                                ("zero_hotpath_callback" 1) ("lookahead_depth" 2)))
              (bad-cb     (hash ("contract_version" 1) ("plane_origin" 2)
                                ("open_strata_count" 4) ("target_stratum_id" 0)
                                ("zero_hotpath_callback" 0) ("lookahead_depth" 2))))
          (check (with-catch (lambda (_) #t) (lambda () (validate-plane2-command! bad-origin) #f)) => #t)
          (check (with-catch (lambda (_) #t) (lambda () (validate-plane2-command! bad-cb) #f)) => #t))
        ;; 3. Static Plane-3 source purity contract across all Plane-3 native actuators
        (for-each
          (lambda (p)
            (check (.call ResidencyBoundaryContract. .assert-plane3-file-purity! p) => #t))
          '("csrc/include/kont_residency_contract.h"
            "csrc/include/kont_emmu_gguf_kexb.h"
            "csrc/core/emmu_gguf_kexb.c"
            "csrc/include/kont_emmu_q2_codec.h"
            "csrc/core/emmu_q2_codec.c"
            "csrc/include/kont_emmu_ephemeral_arena.h"
            "csrc/core/emmu_ephemeral_arena.c"
            "csrc/include/kont_emmu_gpu_vpt.h"
            "csrc/core/emmu_gpu_vpt.c"
            "csrc/include/platform/apple_silicon.h"
            "csrc/include/kont_metal_vpt_moe.h"
            "csrc/backends/metal/metal_vpt_q4_moe.m"))
        (check (mesh-stratum-gpu-dtype m4 +stratum-native-zero-copy+) => 0)
        (check (mesh-stratum-gpu-dtype m4 +stratum-compact-q2+) => 1)
        (let ((m6 (mesh-register-stratum (mesh-register-stratum ComposedStrataMesh. ImportanceQuantZeroCopyStratum.) BlockQuantZeroCopyStratum.)))
          (check (mesh-stratum-gpu-dtype m6 +stratum-native-iq4-xs+) => 2)
          (check (mesh-stratum-gpu-dtype m6 +stratum-native-q4-k+) => 3))
        ;; 4. Inversion-of-control ActuatorPortProto + ComposableResidencyDriverProto + Stages
        (let* ((called 0)
               (staged-vpt 0)
               (flipped-bank 0)
               (port (.mix (.o attach-fn: (lambda (m p rc aw ld) (set! called (+ called 1)) 0)
                               vpt-stage-pte-fn: (lambda (v c l e p ep) (set! staged-vpt (+ staged-vpt 1)) 0)
                               vpt-publish-bank-fn: (lambda (v c ep) (set! flipped-bank (+ flipped-bank 1)) flipped-bank))
                           ActuatorPortProto.))
               (drv  (make-composable-residency-driver 'mock-model port strata-mesh: m4))
               (st   (make-composed-residency-stage m4 trigger-every: 1))
               (pst  (make-ephemeral-promotion-stage m4 min-burst-hits: 4 trigger-every: 4))
               (vst  (make-vpt-migration-stage m4 port vpt-ref: 'mock-vpt target-stratum-id: 1 trigger-every: 2))
               (res  (.call st .run! #f 1))
               (prom (.call pst .decide-promotions '((0 9 7) (1 12 2) (2 15 5))))
               (vres (.call vst .migrate-batch! '((0 9 pte0) (2 15 pte1)) 42)))
          (check (.call drv .attach-kexb1! "/tmp/mock.kexb1") => #t)
          (check called => 1)
          (check (hash-get res "contract_verified") => #t)
          (check (hash-get res "open_strata_count") => 4)
          (check prom => '((0 . 9) (2 . 15)))
          (check staged-vpt => 2)
          (check flipped-bank => 1)
          (check (hash-get vres "staged_ptes") => 2)
          (check (hash-get vres "active_bank") => 1)
          (check (hash-get vres "contract_verified") => #t)))))))
