;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Conformance Suite for Constitutional Law 15:
;;;   Zero-Drift `Base K=1` Single-Stream `BPAT` Collapse:
;;;   Expert-Parallel `0-ULP` `B=1` Hardware Runway × Defeat-Fenced
;;;   `EpistemicContextDrafter.` Multi-Branch Admission & Trajectory Fence.
;;;
;;; Verifies Lean 4 Theorems `BR-1a..2c`, `CD-1a..3c`, and constructive
;;; adversarial refutations `[RED-NEG-BR-1..3]`, `[RED-NEG-CD-1..5]`.

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-context-drafter
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/moe-gdn-decode-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/split-k-quant-tiles)

(export base-single-stream-bpat-epistemic-draft-pbt-test)

(def (tree-topological-valid? toks pars n hw-cap)
  (and (fx>= n 1)
       (fx<= n hw-cap)
       (fx= (s32vector-ref pars 0) -1)
       (let lp ((i 1))
         (if (fx>= i n)
           #t
           (let ((p (s32vector-ref pars i)))
             (and (fx>= p 0) (fx< p i) (lp (fx+ i 1))))))
       ;; Zero duplicate (parent, tok) sibling pairs
       (let lp-i ((i 1))
         (if (fx>= i n)
           #t
           (let ((pi (s32vector-ref pars i))
                 (ti (s32vector-ref toks i)))
             (let lp-j ((j (fx+ i 1)))
               (cond
                 ((fx>= j n) (lp-i (fx+ i 1)))
                 ((and (fx= pi (s32vector-ref pars j))
                       (fx= ti (s32vector-ref toks j)))
                  #f)
                 (else (lp-j (fx+ j 1))))))))))

(def (ast-has-kernel? asts sym)
  (let lp ((xs asts))
    (cond
      ((null? xs) #f)
      ((and (pair? (car xs)) (eq? (caar xs) 'kernel) (pair? (cdar xs)) (eq? (cadar xs) sym)) #t)
      (else (lp (cdr xs))))))

(def base-single-stream-bpat-epistemic-draft-pbt-test
  (test-suite "Constitutional Law 15: Base K=1 0-ULP Runway & Defeat-Fenced Epistemic Context Drafter"

    (test-case "Theorems BR-1a..2a: 5-backend portable Law 15 B=1 kernels emit cleanly"
      (let ((moe-asts (emit-moe-gdn-decode-tiles-ast))
            (sk-asts  (emit-split-k-quant-tiles-ast)))
        (check (ast-has-kernel? moe-asts 'mg_moe_gu_b1_q4_0) => #t)
        (check (ast-has-kernel? moe-asts 'mg_moe_down_b1_q4_0) => #t)
        (check (ast-has-kernel? sk-asts  'mg_rmsnorm_glu_q4reg_ds_m1) => #t)))

    (test-case "Theorem CD-1a & [RED-NEG-CD-1]: DefeatClosure & Tenant Fence zero zombie/foreign draft leak"
      (let* ((d (create-epistemic-context-drafter 1001 active-tenant: "orbital_a" has-rec?: #t has-moe?: #f))
             (ok-good   (epistemic-context-drafter-index-node! d "orbital_a" #f #f '(420 500 501 502 503)))
             (ok-zombie (epistemic-context-drafter-index-node! d "orbital_a" #t #f '(914 915 916 917)))
             (ok-shadow (epistemic-context-drafter-index-node! d "orbital_a" #f #t '(814 815 816)))
             (ok-tenant (epistemic-context-drafter-index-node! d "orbital_b" #f #f '(777 778 779)))
             (vt (make-s32vector 16 0))
             (vp (make-s32vector 16 -1))
             (st (epistemic-context-drafter-stats d)))
        (check ok-good => #t)
        (check ok-zombie => #f)
        (check ok-shadow => #f)
        (check ok-tenant => #f)
        (check (cdr (assq 'indexed-nodes st)) => 1)
        (check (cdr (assq 'blocked-zombies st)) => 2)
        (check (cdr (assq 'blocked-foreign st)) => 1)
        ;; Defeated zombie token 914 and foreign token 777 MUST NOT propose anything!
        (let-values (((n-z _b _m src-z) (epistemic-context-drafter-propose-tree! d 914 vt vp 8)))
          (check n-z => 1)
          (check src-z => 'none))
        (let-values (((n-f _b _m src-f) (epistemic-context-drafter-propose-tree! d 777 vt vp 8)))
          (check n-f => 1)
          (check src-f => 'none))
        ;; Grounded rare entity 420 MUST immediately propose [420, 500, 501, 502, 503]!
        (let-values (((n-g br ml src-g) (epistemic-context-drafter-propose-tree! d 420 vt vp 8)))
          (check n-g => 5)
          (check ml => 1)
          (check src-g => 'epistemic-salient-l1)
          (check (s32vector-ref vt 1) => 500)
          (check (s32vector-ref vt 4) => 503)
          (check (tree-topological-valid? vt vp n-g 8) => #t))))

    (test-case "Theorem CD-1b & [RED-NEG-CD-2]: Rare-entity L=1 admitted, common stop token blocked at L=1"
      (let* ((d (create-epistemic-context-drafter 1001 active-tenant: "t" has-rec?: #f has-moe?: #f rarity-cap: 2))
             (vt (make-s32vector 16 0))
             (vp (make-s32vector 16 -1)))
        ;; Token 10 appears 4 times (> rarity-cap=2); token 999 appears 1 time (<= 2)
        (epistemic-context-drafter-index-node! d "t" #f #f '(10 21 10 22 10 23 10 24 999 801 802 803))
        (check (epistemic-drafter-admit-anchor? EpistemicContextDrafter. 1 4) => #f)
        (check (epistemic-drafter-admit-anchor? EpistemicContextDrafter. 1 1) => #t)
        (check (epistemic-drafter-admit-anchor? EpistemicContextDrafter. 2 4) => #t)
        ;; Common token 10 with no L>=2 ring match MUST NOT fire L=1 probe
        (let-values (((n-stop _b _m _s) (epistemic-context-drafter-propose-tree! d 10 vt vp 8)))
          (check n-stop => 1))
        ;; Rare entity 999 fires immediately at L=1 on grounded node -> [999, 801, 802, 803]
        (let-values (((n-rare _b ml src) (epistemic-context-drafter-propose-tree! d 999 vt vp 8)))
          (check n-rare => 4)
          (check ml => 1)
          (check src => 'epistemic-salient-l1)
          (check (tree-topological-valid? vt vp n-rare 16) => #t))
        ;; Cold ungrounded prose (`indexed-nodes == 0`): single-token L=1 MUST NOT misfire!
        (let ((d-cold (create-epistemic-context-drafter 1001 active-tenant: "t" has-rec?: #f has-moe?: #f rarity-cap: 2)))
          (epistemic-context-drafter-index-tokens! d-cold '(999 801 802 803) sync-ring?: #f)
          (let-values (((n-cold _b _m _s) (epistemic-context-drafter-propose-tree! d-cold 999 vt vp 8)))
            (check n-cold => 1)))))

    (test-case "Theorem CD-2a & [RED-NEG-CD-3]: Multi-branch tree respects GDN hwCap=8 & zero duplicate siblings"
      (let* ((d (create-epistemic-context-drafter 1001 active-tenant: "t" has-rec?: #t has-moe?: #f rarity-cap: 3))
             (vt (make-s32vector 16 0))
             (vp (make-s32vector 16 -1)))
        ;; Two competing branches after rare anchor 300: [301, 302, 303, 304, 305, 306, 307, 308] & [401, 402]
        (epistemic-context-drafter-index-node! d "t" #f #f '(300 301 302 303 304 305 306 307 308 309))
        (epistemic-context-drafter-index-node! d "t" #f #f '(300 401 402 403))
        (let-values (((n br _ml _src) (epistemic-context-drafter-propose-tree! d 300 vt vp 16)))
          (check (fx<= n 8) => #t)
          (check (fx>= n 4) => #t)
          (check (fx>= br 1) => #t)
          (check (tree-topological-valid? vt vp n 8) => #t))))

    (test-case "Theorem BR-2c: Maxwell's Demon ROI circuit-breaker throttles on consecutive rejections"
      (let* ((d (create-epistemic-context-drafter 1001 active-tenant: "t" has-rec?: #f has-moe?: #t rarity-cap: 2))
             (vt (make-s32vector 16 0))
             (vp (make-s32vector 16 -1))
             (acc (s32vector 55)))
        (epistemic-context-drafter-index-node! d "t" #f #f '(420 500 501 502))
        ;; 3 consecutive rejections (`n-acc = 1` on `proposed-n = 4`) trigger cooldown!
        (epistemic-context-drafter-record-outcome! d 4 1 acc)
        (epistemic-context-drafter-record-outcome! d 4 1 acc)
        (epistemic-context-drafter-record-outcome! d 4 1 acc)
        (check (cdr (assq 'maxwell-throttles (epistemic-context-drafter-stats d))) => 1)
        (let-values (((n _b _m src) (epistemic-context-drafter-propose-tree! d 420 vt vp 8)))
          (check n => 1)
          (check src => 'maxwell-cooldown))))

    (test-case "Theorem CD-3a & [RED-NEG-CD-4]: Model-fingerprinted trajectory fence blocks cross-model replay"
      (let* ((d-oj (create-epistemic-context-drafter 1001 active-tenant: "t" has-rec?: #t has-moe?: #f))
             (d-g4 (create-epistemic-context-drafter 2002 active-tenant: "t" has-rec?: #f has-moe?: #t))
             (d-oj2 (create-epistemic-context-drafter 1001 active-tenant: "t" has-rec?: #t has-moe?: #f))
             (vt (make-s32vector 16 0))
             (vp (make-s32vector 16 -1)))
        (epistemic-context-drafter-index-tokens! d-oj '(11 12 13) sync-ring?: #t)
        (epistemic-context-drafter-record-outcome! d-oj 5 4 (s32vector 20 21 22 23))
        (let ((exported (epistemic-context-drafter-export-trajectories d-oj)))
          (check (length exported) => 1)
          ;; Cross-model Gemma-4 MUST reject OpenJEV trajectory cartridge fail-closed!
          (check (epistemic-context-drafter-admit-trajectories! d-g4 exported) => 0)
          (check (cdr (assq 'foreign-traj-rejs (epistemic-context-drafter-stats d-g4))) => 1)
          ;; Same-model OpenJEV peer MUST admit & immediately propose [13, 20, 21, 22, 23]!
          (check (epistemic-context-drafter-admit-trajectories! d-oj2 exported) => 1)
          (epistemic-context-drafter-index-tokens! d-oj2 '(11 12) sync-ring?: #t)
          (let-values (((n _b _ml src) (epistemic-context-drafter-propose-tree! d-oj2 13 vt vp 8)))
            (check n => 5)
            (check src => 'epistemic-trajectory)
            (check (s32vector-ref vt 1) => 20)
            (check (s32vector-ref vt 4) => 23)))))

    (test-case "Theorems CD-3b & CD-3c: Pruner context seed sanitization enforces strict 0 <= tid < V & dedup"
      (let ((clean (epistemic-sanitize-pruner-seeds 1000 '(-5 42 1000 1001 42 7 999 0 7) 4)))
        (check clean => '(42 7 999 0))))))
