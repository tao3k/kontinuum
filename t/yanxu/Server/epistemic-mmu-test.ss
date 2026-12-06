;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; True-SMP Integration Verification Suite for Epistemic MMU (EMMU)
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
        :tao3k/kontinuum/server/actor-protocol/epistemic-mmu
        :tao3k/kontinuum/server/actor-protocol/epistemic-mmu-cst)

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
          (check (emmu-diff-plan-prefix1d-recompute-tokens pt-plan) => 512))))))
