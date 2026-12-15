;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Property-Based Conformance Suite for Defeat-Fenced Epistemic Context
;;; Drafter (`reasoning/temporal-causality/epistemic-context-drafter.ss`).
;;; Zero GPU/tile-pipeline dependencies; directly verifies Lean 4 Theorems
;;; CD-1a..3c, BR-2c, and red-team refutations [RED-NEG-CD-1..5].

(import :std/test
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-context-drafter)

(export epistemic-context-drafter-pure-pbt-test)

(def (tree-topological-valid? toks pars n hw-cap)
  (and (fx>= n 1)
       (fx<= n hw-cap)
       (fx= (s32vector-ref pars 0) -1)
       (let lp ((i 1))
         (if (fx>= i n)
           #t
           (let ((p (s32vector-ref pars i)))
             (and (fx>= p 0) (fx< p i) (lp (fx+ i 1))))))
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

(def epistemic-context-drafter-pure-pbt-test
  (test-suite "EpistemicContextDrafter: DefeatClosure, Tenant Fence, Salience L=1, Maxwell Cooldown & Trajectory Fence"

    (test-case "DefeatClosure and tenant fence block zombie, shadowed, and foreign-tenant nodes"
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
        (let-values (((n-z _b _m src-z) (epistemic-context-drafter-propose-tree! d 914 vt vp 8)))
          (check n-z => 1)
          (check src-z => 'none))
        (let-values (((n-f _b _m src-f) (epistemic-context-drafter-propose-tree! d 777 vt vp 8)))
          (check n-f => 1)
          (check src-f => 'none))
        (let-values (((n-g _b ml src-g) (epistemic-context-drafter-propose-tree! d 420 vt vp 8)))
          (check n-g => 5)
          (check ml => 1)
          (check src-g => 'epistemic-salient-l1)
          (check (s32vector-ref vt 1) => 500)
          (check (s32vector-ref vt 4) => 503)
          (check (tree-topological-valid? vt vp n-g 8) => #t))))

    (test-case "Rare-entity L=1 salience blocks common stop tokens and ungrounded cold prose"
      (let* ((d (create-epistemic-context-drafter 1001 active-tenant: "t" has-rec?: #f has-moe?: #f rarity-cap: 2))
             (vt (make-s32vector 16 0))
             (vp (make-s32vector 16 -1)))
        (epistemic-context-drafter-index-node! d "t" #f #f '(10 21 10 22 10 23 10 24 999 801 802 803))
        (check (epistemic-drafter-admit-anchor? EpistemicContextDrafter. 1 4) => #f)
        (check (epistemic-drafter-admit-anchor? EpistemicContextDrafter. 1 1) => #t)
        (check (epistemic-drafter-admit-anchor? EpistemicContextDrafter. 2 4) => #t)
        (let-values (((n-stop _b _m _s) (epistemic-context-drafter-propose-tree! d 10 vt vp 8)))
          (check n-stop => 1))
        (let-values (((n-rare _b ml src) (epistemic-context-drafter-propose-tree! d 999 vt vp 8)))
          (check n-rare => 4)
          (check ml => 1)
          (check src => 'epistemic-salient-l1)
          (check (tree-topological-valid? vt vp n-rare 16) => #t))
        (let ((d-cold (create-epistemic-context-drafter 1001 active-tenant: "t" has-rec?: #f has-moe?: #f rarity-cap: 2)))
          (epistemic-context-drafter-index-tokens! d-cold '(999 801 802 803) sync-ring?: #f)
          (let-values (((n-cold _b _m _s) (epistemic-context-drafter-propose-tree! d-cold 999 vt vp 8)))
            (check n-cold => 1)))))

    (test-case "Multi-branch tree respects GDN hwCap=8, zero duplicate siblings, and Maxwell cooldown"
      (let* ((d (create-epistemic-context-drafter 1001 active-tenant: "t" has-rec?: #t has-moe?: #f rarity-cap: 3))
             (vt (make-s32vector 16 0))
             (vp (make-s32vector 16 -1)))
        (epistemic-context-drafter-index-node! d "t" #f #f '(300 301 302 303 304 305 306 307 308 309))
        (epistemic-context-drafter-index-node! d "t" #f #f '(300 401 402 403))
        (let-values (((n br _ml _src) (epistemic-context-drafter-propose-tree! d 300 vt vp 16)))
          (check (fx<= n 8) => #t)
          (check (fx>= n 4) => #t)
          (check (fx>= br 1) => #t)
          ;; Equal-length anchor postings tie-break in favor of the higher (more recent) posting offset!
          (check (s32vector-ref vt 1) => 401)
          (check (tree-topological-valid? vt vp n 8) => #t))
        ;; Trigger 3 consecutive rejections -> Maxwell's Demon cooldown throttles drafts
        (let ((acc (s32vector 55)))
          (epistemic-context-drafter-record-outcome! d 4 1 acc)
          (epistemic-context-drafter-record-outcome! d 4 1 acc)
          (epistemic-context-drafter-record-outcome! d 4 1 acc))
        (check (cdr (assq 'maxwell-throttles (epistemic-context-drafter-stats d))) => 1)
        (let-values (((n _b _m src) (epistemic-context-drafter-propose-tree! d 300 vt vp 8)))
          (check n => 1)
          (check src => 'maxwell-cooldown))))

    (test-case "Model-fingerprinted trajectory fence blocks cross-model replay and pruner seeds sanitize strictly"
      (let* ((d-a  (create-epistemic-context-drafter 1001 active-tenant: "t" has-rec?: #t has-moe?: #f))
             (d-b  (create-epistemic-context-drafter 2002 active-tenant: "t" has-rec?: #f has-moe?: #t))
             (d-a2 (create-epistemic-context-drafter 1001 active-tenant: "t" has-rec?: #t has-moe?: #f))
             (vt   (make-s32vector 16 0))
             (vp   (make-s32vector 16 -1)))
        (epistemic-context-drafter-index-tokens! d-a '(11 12 13) sync-ring?: #t)
        (epistemic-context-drafter-record-outcome! d-a 5 4 (s32vector 20 21 22 23))
        (let ((exported (epistemic-context-drafter-export-trajectories d-a)))
          (check (length exported) => 1)
          (check (epistemic-context-drafter-admit-trajectories! d-b exported) => 0)
          (check (cdr (assq 'foreign-traj-rejs (epistemic-context-drafter-stats d-b))) => 1)
          (check (epistemic-context-drafter-admit-trajectories! d-a2 exported) => 1)
          (epistemic-context-drafter-index-tokens! d-a2 '(11 12) sync-ring?: #t)
          (let-values (((n _b _ml src) (epistemic-context-drafter-propose-tree! d-a2 13 vt vp 8)))
            (check n => 5)
            (check src => 'epistemic-trajectory)
            (check (s32vector-ref vt 1) => 20)
            (check (s32vector-ref vt 4) => 23))))
      (check (epistemic-sanitize-pruner-seeds 1000 '(-5 42 1000 1001 42 7 999 0 7) 4)
             => '(42 7 999 0)))))
