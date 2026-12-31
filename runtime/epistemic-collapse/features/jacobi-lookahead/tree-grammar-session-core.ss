;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Pure MTP verify-cap laws, cooldown stash macros, and multi-branch tree-V builder.

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/std/contracts/objects
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        "../structural-grammar/types.ss"
        "types.ss"
        "engine.ss"
        "device-driver.ss"
        "multi-branch-draft-pool.ss")

(export #t)

(def (%now-us) => :flonum
  (fl* (host-clock-now-s) 1000000.0))

;; Hygienic `defrules` macros for `SMH-4a` zero-CB cooldown hidden-state stashing:
;; preserves `0` `blk.N` GPU CBs during cooldown while capturing contiguous `(h, tok)`
;; states in UMA so canary wake restores exact `base-pos + 1 == main-pos` in 1 batched CB.
(defrules sync-or-stash-mtp-b1-pre! ()
  ((_ planner d has-slot? cur-tok)
   (sync-or-stash-mtp-b1-pre! planner d has-slot? cur-tok #f))
  ((_ planner d has-slot? cur-tok was-cd?)
   (let ((hs? has-slot?)
         (cd? (or was-cd? (jacobi-device-mtp-in-cooldown? d))))
     (cond
       ((.call RateDistortionContractMixin. mtp-b1-presync-admissible? hs? cd?)
        (jacobi-planner-sync-b1-pre! planner cur-tok))
       ((and hs? cd?)
        (jacobi-planner-stash-b1-cooldown! planner cur-tok))))))

(defrules sync-or-stash-mtp-non-mtp-post! ()
  ((_ planner d has-slot? out-accepted n-acc pos0 non-compact?)
   (sync-or-stash-mtp-non-mtp-post! planner d has-slot? out-accepted n-acc pos0 non-compact? #f))
  ((_ planner d has-slot? out-accepted n-acc pos0 non-compact? was-cd?)
   (let ((hs? has-slot?)
         (cd? (or was-cd? (jacobi-device-mtp-in-cooldown? d)))
         (na  n-acc)
         (nc? non-compact?))
     (cond
       ((.call RateDistortionContractMixin. mtp-non-mtp-postsync-admissible? hs? cd? na nc?)
        (jacobi-planner-sync-non-mtp-post! planner out-accepted na pos0))
       ((and hs? cd? (fx>= na 2) (not nc?))
        (jacobi-planner-stash-non-mtp-post-cooldown! planner out-accepted na pos0))))))

;; Pure Lean-bound Over-RAM Recurrent MoE MTP Verify Cap
;; (`BeyondBandwidthFrSpecHybridTreeAndWarpCoalescerSafety.lean` Theorem 20):
(def (mtp-effective-verify-cap (has-moe? : :boolean) (has-rec? : :boolean) (room : :fixnum)) => :fixnum
  (let ((hw (cond ((and has-moe? has-rec?) 3)
                  (has-rec? 8)
                  (else 16))))
    (fxmax 1 (fxmin hw room))))

;; Pure Lean-bound Over-RAM Optimal `B = 2` Native MTP Verify Cap
;; (`Q6kZeroBarrierMultiRowAndBatchedMtpPrefillSafety.lean` Section 4):
(def (mtp-overram-verify-cap (has-moe? : :boolean) (has-rec? : :boolean)
                             (over-ram? : :boolean) (room : :fixnum)) => :fixnum
  (let ((hw (cond ((and has-moe? has-rec? over-ram?) 2)
                  ((and has-moe? has-rec?) 3)
                  (has-rec? 8)
                  (else 16))))
    (fxmax 1 (fxmin hw room))))

;; Pure Lean-bound Over-RAM Silence-Warm Native MTP `B = 2` Turn Admission:
(def (mtp-overram-b2-turn-admissible? (over-ram? : :boolean)
                                      (split-ind-ready? : :boolean)
                                      (mtp-warm? : :boolean)
                                      (mtp-kv-synced? : :boolean)
                                      (hot0 : :fixnum)
                                      (n-exp : :fixnum)) => :boolean
  (if (not over-ram?)
    #t
    (and split-ind-ready? mtp-warm? mtp-kv-synced?
         (fx> n-exp 0)
         (fx>= (fx* (fxmax 0 hot0) 100) (fx* n-exp 30)))))

;; Pure Lean-bound Over-RAM 1-CB cold-compile & one-time prefill-handoff ROI filter:
(def (overram-wave-roi-cold?
       (cold-tape? : :boolean)
       (has-moe? : :boolean)
       (has-rec? : :boolean)
       (split-ind-batch-1cb-hit? : :boolean)
       (handoff-io? : :boolean := #f)) => :boolean
  (or handoff-io?
      (and cold-tape?
           (or (not (and has-moe? has-rec?))
               split-ind-batch-1cb-hit?))))

;; Construct a strictly valid topological branching tree `V` (`[0 .. v-n)`)
;; anchored at `root-tok` (`parent[0] = -1`, `0 <= parent[i] < i`, zero duplicate
;; `(parent, tok)` sibling pairs) bounded by hardware Zero-Blit capacity.
;; Returns `(values v-n branch-count grammar-nodes-added)`.
(def (jacobi-build-multibranch-tree-v! (pool : multi-branch-draft-pool) (p2 : :fixnum) (p1 : :fixnum)
                                       (root-tok : :fixnum) (out-toks : :s32vector) (out-pars : :s32vector)
                                       (cap : :fixnum) (has-rec? : :boolean) (grammar-opt #f)
                                       (sub-ms-slot-opt #f) (roi-budget : :fixnum := 0))
  (let* ((hw-lim (if has-rec? +jacobi-gdn-zero-blit-cap+ +jacobi-pure-attn-tree-cap+))
         (lim    (fxmax 1 (fxmin (fxmin cap hw-lim)
                                 (fxmin (s32vector-length out-toks) (s32vector-length out-pars)))))
         (n 1) (branches 0) (gram-n 0))
    (s32vector-set! out-toks 0 root-tok)
    (s32vector-set! out-pars 0 -1)
    (letrec ((has-child?
               (lambda ((par : :fixnum) (tok : :fixnum)) => :boolean
                 (let lp ((i (fx+ par 1))) => :boolean
                   (cond ((fx>= i n) #f)
                         ((and (fx= (s32vector-ref out-pars i) par) (fx= (s32vector-ref out-toks i) tok)) #t)
                         (else (lp (fx+ i 1)))))))
             (child-count
               (lambda ((par : :fixnum)) => :fixnum
                 (let lp ((i (fx+ par 1)) (c 0 :- :fixnum)) => :fixnum
                   (if (fx>= i n) c
                     (lp (fx+ i 1) (if (fx= (s32vector-ref out-pars i) par) (fx+ c 1) c))))))
             (add-node!
               (lambda ((par : :fixnum) (tok : :fixnum))
                 (if (or (fx>= n lim) (fx< par 0) (fx>= par n) (fx< tok 0) (has-child? par tok))
                   #f
                   (let ((idx n) (prev-c (child-count par)))
                     (s32vector-set! out-toks idx tok) (s32vector-set! out-pars idx par)
                     (set! n (fx+ n 1))
                     (when (fx> prev-c 0) (set! branches (fx+ branches 1)))
                     idx))))
             (append-chain!
               (lambda ((start-par : :fixnum) (vec : :s32vector) (max-k : :fixnum)) => :fixnum
                 (let ((vlen (fxmin max-k (s32vector-length vec))))
                   (let lp ((i 0) (par start-par :- :fixnum)) => :fixnum
                     (if (or (fx>= i vlen) (fx>= n lim)) par
                       (let ((idx (add-node! par (s32vector-ref vec i))))
                         (if idx (lp (fx+ i 1) (:- idx :fixnum)) par))))))))
      (if (fx<= lim 1)
        (values 1 0 0)
        (let* ((root-bg   (mb-pool-query-bigram-branches pool p1 root-tok))
               (root-tg   (mb-pool-query-trigram pool p2 p1 root-tok))
               (g-buf     (and grammar-opt (StructuralGrammarOracleIface? grammar-opt) (make-s32vector 8 0)))
               (g-forced  (if g-buf (fxmax 0 (fxmin 8 (:- (StructuralGrammarOracleIface-probe-forced-span! grammar-opt root-tok g-buf 8) :fixnum))) 0))
               (g-closed-buf (and g-buf (make-s32vector 8 0)))
               (g-closed  (if g-closed-buf (fxmax 0 (fxmin 8 (:- (StructuralGrammarOracleIface-probe-closed-set! grammar-opt root-tok g-closed-buf 8) :fixnum))) 0))
               (strong-bg? (and (pair? root-bg) (s32vector? (car root-bg)) (fx>= (s32vector-length (car root-bg)) 2)))
               (skip-weak-prose? (and (fx= roi-budget 0) (not root-tg) (not strong-bg?) (fx= g-forced 0) (fx= g-closed 0))))
          (if skip-weak-prose?
            (values 1 0 0)
            (let* ((has-alt?  (or (fx> (length root-bg) 1) (fx> g-closed 1)))
                   (fork-res  (cond
                                ((not has-alt?) 0)
                                ((fx<= lim 4)   1)
                                ((fx<= lim 8)   2)
                                (else           4)))
                   (spine-lim (fxmax 2 (fx- lim fork-res)))
                   (spine-nodes (make-s32vector lim 0))
                   (spine-len 1))
          (s32vector-set! spine-nodes 0 0)
          (let ((neural-spine? #f))
            (cond
              ((fx> g-forced 0)
               (let lp ((i 0) (par 0))
                 (when (and (fx< i g-forced) (fx< n spine-lim))
                   (let ((idx (add-node! par (s32vector-ref g-buf i))))
                     (when idx
                       (set! gram-n (fx+ gram-n 1))
                       (s32vector-set! spine-nodes spine-len idx)
                       (set! spine-len (fx+ spine-len 1))
                       (lp (fx+ i 1) idx))))))
              ((and (fx> roi-budget 0) sub-ms-slot-opt (SubMsDraftSlotIface? sub-ms-slot-opt))
               (let* ((want  (fxmin 4 (fx- lim 1)))
                      (s-tmp (make-s32vector want 0))
                      (sn    (fxmax 0 (fxmin want
                                             (:- (SubMsDraftSlotIface-propose-lookahead!
                                                   sub-ms-slot-opt root-tok s-tmp want)
                                                 :fixnum)))))
                 (let lp ((i 0) (par 0))
                   (when (and (fx< i sn) (fx< n lim))
                     (let ((idx (add-node! par (s32vector-ref s-tmp i))))
                       (when idx
                         (set! neural-spine? #t)
                         (s32vector-set! spine-nodes spine-len idx)
                         (set! spine-len (fx+ spine-len 1))
                         (lp (fx+ i 1) idx)))))))
              (else (void)))
            (when (fx= n 1)
              (let hop ((q2 p2) (q1 p1) (q0 root-tok) (par 0) (hops 0))
                (when (and (fx< n spine-lim) (fx< hops 8))
                  (let* ((tg (mb-pool-query-trigram pool q2 q1 q0))
                         (ch (cond
                               (tg tg)
                               (else
                                (let ((bgs (mb-pool-query-bigram-branches pool q1 q0)))
                                  (and (pair? bgs) (car bgs)))))))
                    (when (and (s32vector? ch) (fx> (s32vector-length ch) 0))
                      (let ((clen (s32vector-length ch)))
                        (let lp ((i 0) (cp par) (c2 q2) (c1 q1) (c0 q0))
                          (if (or (fx>= i clen) (fx>= n spine-lim))
                            (when (not (fx= cp par))
                              (hop c2 c1 c0 cp (fx+ hops 1)))
                            (let* ((tk  (s32vector-ref ch i))
                                   (idx (add-node! cp tk)))
                              (if idx
                                (begin
                                  (s32vector-set! spine-nodes spine-len idx)
                                  (set! spine-len (fx+ spine-len 1))
                                  (lp (fx+ i 1) idx c1 c0 tk))
                                (when (not (fx= cp par))
                                  (hop c2 c1 c0 cp (fx+ hops 1)))))))))))))
            (when (and (not (and neural-spine? has-rec?)) (pair? root-bg) (fx< n lim))
              (for-each
                (lambda (ch)
                  (when (and (s32vector? ch) (fx> (s32vector-length ch) 0) (fx< n lim))
                    (let ((idx (add-node! 0 (s32vector-ref ch 0))))
                      (when (and idx (fx> (s32vector-length ch) 1) (fx< n lim))
                        (add-node! idx (s32vector-ref ch 1))))))
                root-bg))
            (when (and (fx> g-closed 0) (fx< n lim))
              (let ((g-take (fxmin g-closed (if (fx<= lim 8) 3 5))))
                (do ((i 0 (fx+ i 1))) ((or (fx>= i g-take) (fx>= n lim)))
                  (when (add-node! 0 (s32vector-ref g-closed-buf i))
                    (set! gram-n (fx+ gram-n 1))))))
            (when (and (not (and neural-spine? has-rec?)) (fx>= spine-len 2) (fx< n lim))
              (do ((si 1 (fx+ si 1))) ((or (fx>= si spine-len) (fx>= n lim)))
                (let* ((s-idx (s32vector-ref spine-nodes si))
                       (p-idx (s32vector-ref out-pars s-idx))
                       (bgs   (mb-pool-query-bigram-branches
                                pool (s32vector-ref out-toks p-idx) (s32vector-ref out-toks s-idx))))
                  (when (and (pair? bgs) (pair? (cdr bgs)))
                    (let ((alt (cadr bgs)))
                      (when (and (s32vector? alt) (fx> (s32vector-length alt) 0))
                        (add-node! s-idx (s32vector-ref alt 0))))))))
            (values n branches gram-n)))))))))
