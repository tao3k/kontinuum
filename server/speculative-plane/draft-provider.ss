;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage XXI-2 (ADR-0071 Step 2): Pluggable `DraftProvider` Chain Outputting
;;; Unified `SpecFrontier` Trees (`server/speculative-plane/draft-provider.ss`).
;;;
;;; Replaces the empty Lineage-only `mode="tree"` stub on cold prompts with a
;;; clean priority-ordered provider chain (zero duplicate ad-hoc branches):
;;;   1. `LineageSuffix`      (0 ms warm suffix/n-gram multi-branch tree)
;;;   2. `ExternalTinyDraft`  (pluggable external draft model / native `mtp.*` head,
;;;                            cuts 27B cold wave traffic 30.0 -> ~8.6 GB = -71.3%)
;;;   3. `SelfSpecTopKTree`   (zero-extra-RAM cold multi-branch top-K tree from
;;;                            T=1 logits via `c-kont-engine-row-topk-s32` +
;;;                            coalesced `B=K` greedy branch expansion)
;;;
;;; Exact draft accounting invariant (`Step2DraftProviderMixedDepthMoe.lean` Thm 1,
;;; closes BUG E): returns exact `(values frontier n-branches drafted-nodes provider-id)`
;;; where `drafted-nodes = max(0, committed-nodes - 1)` (`0` on root-only fallback).
;;;
;;; Typed AOT hot-path module (consumes POO-lowered snapshots): ZERO `Any`/`:t`, ZERO `(thread-sleep!`.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-wave-runtime :std/sync/atomic
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime
        :tao3k/kontinuum/std/algorithms/lineage-pool
        :tao3k/kontinuum/std/algorithms/diamond-suffix-salvage
        :tao3k/kontinuum/std/algorithms/smooth-roofline
        :tao3k/kontinuum/std/algorithms/epistemic-governor
        :tao3k/kontinuum/std/algorithms/latent-micro-propagator
        :tao3k/kontinuum/server/scheduler-plane/serve-types
        :tao3k/kontinuum/server/scheduler-plane/post-bandwidth-live-bridge
        :tao3k/kontinuum/server/speculative-plane/spec-pipeline
        :tao3k/kontinuum/server/speculative-plane/spec-tree-actors)

(export (struct-out draft-provider)
        register-external-draft-provider!
        unregister-external-draft-provider!
        active-external-draft-provider
        register-frontier-lookahead-hook!
        unregister-frontier-lookahead-hook!
        adaptive-topk-branch-k
        propose-symbolic-dfa-tree-frontier!
        propose-lineage-tree-frontier!
        propose-lineage-tree-frontier-scratch!
        salvage-rejected-spec-suffix-zero-ulp
        propose-mtp-head-frontier!
        propose-self-spec-topk-tree-frontier!
        draft-provider-propose-frontier!
        draft-provider-vsync-width-cap
        draft-provider-observe-verified-token!
        draft-provider-cold-novelty-bypass?
        draft-provider-telemetry
        reset-draft-provider-metrics!)

;; Pluggable provider descriptor:
;;   `propose-fn`: `(lambda (st req cur-pos max-w max-b cap) -> (values n-branches drafted-nodes))`
;;                 appending directly into a caller-supplied `spec-tree-frontier` `f`.
(defstruct draft-provider
  ((id         : :symbol)
   (kind       : :symbol)      ;; 'lineage | 'external | 'mtp | 'topk-tree
   (propose-fn : :procedure))  ;; (st req cur-pos max-w max-b f) -> (values nb drafted)
  final: #t)

(def *dp-ext-mu*          (make-mutex 'kont-draft-provider-ext))
(def *dp-ext-provider*    #f)
(def *dp-lookahead-hook*  #f)
(def *dp-lookahead-fires* (make-atomic-fxbox 0))
(def *dp-symbolic-dfa-hits*     (make-atomic-fxbox 0))
(def *dp-symbolic-dfa-tokens*   (make-atomic-fxbox 0))
(def *dp-lineage-hits*          (make-atomic-fxbox 0))
(def *dp-external-hits*         (make-atomic-fxbox 0))
(def *dp-mtp-hits*              (make-atomic-fxbox 0))
(def *dp-topk-tree-hits*        (make-atomic-fxbox 0))
(def *dp-adaptive-k1-waves*     (make-atomic-fxbox 0))
(def *dp-adaptive-branch-waves* (make-atomic-fxbox 0))
(def *dp-root-fallbacks*        (make-atomic-fxbox 0))
(def *dp-drafted-nodes*         (make-atomic-fxbox 0))
(def *dp-lineage-scratch-waves* (make-atomic-fxbox 0))
(def *dp-m8-branch-waves*       (make-atomic-fxbox 0))
(def *dp-hot-suffix-salvages*   (make-atomic-fxbox 0))
(def *dp-closed-set-l2-hits*    (make-atomic-fxbox 0))
(def *dp-cold-novelty-bypasses* (make-atomic-fxbox 0))
(def *dp-l2-ranker-hits*        (make-atomic-fxbox 0))
(def *dp-l2-ranker-tries*       (make-atomic-fxbox 0))
(def *dp-l2-ranker-mu*          (make-mutex 'kont-draft-provider-l2-ranker))
(def *dp-l2-ranker*             (make-latent-propagator-core 32 512 #f))

;; Feed verified tokens into the P-Core L2 closed-set micro-propagator (`0.0 GB/s` DRAM)
;; and track online break-even hit rate (`hits * c_L3 > tries * c_rank`).
(def (draft-provider-observe-verified-token! (tok-id : :fixnum)
                                             (proposed-hit? : :boolean := #f)
                                             (was-closed-set-try? : :boolean := #f)) => :void
  (when was-closed-set-try?
    (atomic-fxbox-fetch-add! *dp-l2-ranker-tries* 1 (memory-order relaxed))
    (when proposed-hit?
      (atomic-fxbox-fetch-add! *dp-l2-ranker-hits* 1 (memory-order relaxed))))
  (when (fx>= tok-id 0)
    (mutex-lock! *dp-l2-ranker-mu*)
    (latent-propagator-observe-verified! *dp-l2-ranker* tok-id #f 0)
    (mutex-unlock! *dp-l2-ranker-mu*))
  (void))

;; Blue-Team R1 cold-novelty fast-bypass predicate (`< 1 us`, zero serial drafting tax).
(def (draft-provider-cold-novelty-bypass? (has-dfa? : :boolean)
                                          (fingerprint-known? : :boolean)
                                          (recent-nsr-pct : :fixnum)) => :boolean
  (cold-novelty-fast-bypass? fingerprint-known? has-dfa? recent-nsr-pct))

;; Rank `2 <= deg <= 16` closed DFA legal candidates using the P-Core L2 micro-propagator
;; strictly gated by online break-even admission, placing the top-ranked legal token first.
(def (%dp-rank-closed-set-in-place! (bbuf : :s32vector) (deg : :fixnum)) => :boolean
  (let ((hits  (atomic-fxbox-ref *dp-l2-ranker-hits* (memory-order acquire)))
        (tries (atomic-fxbox-ref *dp-l2-ranker-tries* (memory-order acquire))))
    (if (and (fx>= deg 2) (fx<= deg 16)
             (or (fx< tries 4) (closed-set-ranker-admitted? hits tries 16000 15)))
      (begin
        (mutex-lock! *dp-l2-ranker-mu*)
        (let-values (((best-tok _top _sec)
                      (latent-propagator-rank-closed-set *dp-l2-ranker* bbuf deg 0.0 1)))
          (mutex-unlock! *dp-l2-ranker-mu*)
          (when (fx>= best-tok 0)
            (let lp ((i 0))
              (when (fx< i deg)
                (if (fx= (s32vector-ref bbuf i) best-tok)
                  (when (fx> i 0)
                    (let ((t0 (s32vector-ref bbuf 0)))
                      (s32vector-set! bbuf 0 best-tok)
                      (s32vector-set! bbuf i t0)))
                  (lp (fx+ i 1))))))
          (atomic-fxbox-fetch-add! *dp-closed-set-l2-hits* 1 (memory-order relaxed))
          #t))
      #f)))

;; 8-slot lock-free CAS scratch pool for zero-alloc multi-branch lineage tree drafting.
;; Each slot stores #(busy-atomic-fxbox lp-scratch btoks-s32 blens-u32).
(def +dp-scratch-slots+ 8)
(def *dp-scratch-pool*
  (let ((v (make-vector +dp-scratch-slots+ #f)))
    (let lp ((i 0))
      (when (fx< i +dp-scratch-slots+)
        (vector-set! v i
          (vector (make-atomic-fxbox 0)
                  (lineage-pool-make-scratch)
                  (make-s32vector 32 0)
                  (make-u32vector 4 0)))
        (lp (fx+ i 1))))
    v))
(def *dp-scratch-cursor* (make-atomic-fxbox 0))

(def (%dp-acquire-scratch-slot!)
  (let ((start (fxand (atomic-fxbox-fetch-add! *dp-scratch-cursor* 1 (memory-order relaxed)) 7)))
    (let lp ((off 0))
      (if (fx>= off +dp-scratch-slots+)
        (values -1 (lineage-pool-make-scratch) (make-s32vector 32 0) (make-u32vector 4 0))
        (let* ((idx  (fxand (fx+ start off) 7))
               (slot (vector-ref *dp-scratch-pool* idx))
               (busy (vector-ref slot 0)))
          (if (fx= (atomic-fxbox-compare-and-swap! busy 0 1 (memory-order acquire-release)) 0)
            (values idx (vector-ref slot 1) (vector-ref slot 2) (vector-ref slot 3))
            (lp (fx+ off 1))))))))

(def (%dp-release-scratch-slot! (idx : :fixnum)) => :void
  (when (and (fx>= idx 0) (fx< idx +dp-scratch-slots+))
    (let ((busy (vector-ref (vector-ref *dp-scratch-pool* idx) 0)))
      (atomic-fxbox-set! busy 0 (memory-order release))))
  (void))

(def (register-external-draft-provider! (prov : draft-provider)) => :void
  (mutex-lock! *dp-ext-mu*)
  (set! *dp-ext-provider* prov)
  (mutex-unlock! *dp-ext-mu*)
  (void))

(def (unregister-external-draft-provider!) => :void
  (mutex-lock! *dp-ext-mu*)
  (set! *dp-ext-provider* #f)
  (mutex-unlock! *dp-ext-mu*)
  (void))

(def (active-external-draft-provider)
  (mutex-lock! *dp-ext-mu*)
  (let ((p *dp-ext-provider*))
    (mutex-unlock! *dp-ext-mu*)
    p))

;; Lane-B PLE/MoE lookahead hook invoked immediately whenever a speculative
;; frontier proposes `drafted-nodes > 0`, prefetching cold strata BEFORE GPU verify.
(def (register-frontier-lookahead-hook! (fn : :procedure)) => :void
  (mutex-lock! *dp-ext-mu*)
  (set! *dp-lookahead-hook* fn)
  (mutex-unlock! *dp-ext-mu*)
  (void))

(def (unregister-frontier-lookahead-hook!) => :void
  (mutex-lock! *dp-ext-mu*)
  (set! *dp-lookahead-hook* #f)
  (mutex-unlock! *dp-ext-mu*)
  (void))

(def (%fire-frontier-lookahead! (f : spec-tree-frontier) (drafted : :fixnum) (prov-id : :symbol)) => :void
  (when (fx> drafted 0)
    (mutex-lock! *dp-ext-mu*)
    (let ((hk *dp-lookahead-hook*))
      (mutex-unlock! *dp-ext-mu*)
      (when (procedure? hk)
        (atomic-fxbox-fetch-add! *dp-lookahead-fires* 1 (memory-order relaxed))
        (hk f drafted prov-id))))
  (void))

(def (reset-draft-provider-metrics!) => :void
  (atomic-fxbox-set! *dp-symbolic-dfa-hits* 0 (memory-order release))
  (atomic-fxbox-set! *dp-symbolic-dfa-tokens* 0 (memory-order release))
  (atomic-fxbox-set! *dp-lineage-hits* 0 (memory-order release))
  (atomic-fxbox-set! *dp-external-hits* 0 (memory-order release))
  (atomic-fxbox-set! *dp-mtp-hits* 0 (memory-order release))
  (atomic-fxbox-set! *dp-topk-tree-hits* 0 (memory-order release))
  (atomic-fxbox-set! *dp-adaptive-k1-waves* 0 (memory-order release))
  (atomic-fxbox-set! *dp-adaptive-branch-waves* 0 (memory-order release))
  (atomic-fxbox-set! *dp-root-fallbacks* 0 (memory-order release))
  (atomic-fxbox-set! *dp-drafted-nodes* 0 (memory-order release))
  (atomic-fxbox-set! *dp-lookahead-fires* 0 (memory-order release))
  (atomic-fxbox-set! *dp-lineage-scratch-waves* 0 (memory-order release))
  (atomic-fxbox-set! *dp-m8-branch-waves* 0 (memory-order release))
  (atomic-fxbox-set! *dp-hot-suffix-salvages* 0 (memory-order release))
  (atomic-fxbox-set! *dp-closed-set-l2-hits* 0 (memory-order release))
  (atomic-fxbox-set! *dp-cold-novelty-bypasses* 0 (memory-order release))
  (atomic-fxbox-set! *dp-l2-ranker-hits* 0 (memory-order release))
  (atomic-fxbox-set! *dp-l2-ranker-tries* 0 (memory-order release))
  (void))

;; Lean Thm 4 (`Step4AdaptiveDraftLinearFastpathAndMtp.lean`): confidence-adaptive
;; root branch pruning (`p0 >= p-hi -> 1`, `p0 >= p-mid -> min(2, max-b)`, else `max-b`).
(def (adaptive-topk-branch-k (max-b : :fixnum) (p0 : :flonum)
                             (p-mid : :flonum := 0.30) (p-hi : :flonum := 0.55))
  => :fixnum
  (cond
    ((fx<= max-b 1) 1)
    ((>= p0 p-hi) 1)
    ((>= p0 p-mid) (fxmin 2 max-b))
    (else max-b)))

;; Tier 2b: Native zero-extra-model-RAM `MTPHead` linear draft projector.
(def (propose-mtp-head-frontier! model (root-tok : :fixnum) (max-w : :fixnum)
                                 (eos : :fixnum) (f : spec-tree-frontier))
  (let ((w (fxmax 0 (fxmin 8 max-w))))
    (if (or (fx<= w 0) (not model) (fx= (model-has-mtp-head model) 0))
      (values 0 0)
      (let* ((buf (make-s32vector w -1))
             (got (model-mtp-propose-s32! model #f root-tok w eos buf))
             (added 0))
        (let lp ((i 0) (par 0))
          (when (and (fx< i got) (fx>= par 0))
            (let ((nid (spec-tree-atomic-append! f par (s32vector-ref buf i))))
              (when (fx> nid 0)
                (set! added (fx+ added 1))
                (lp (fx+ i 1) nid)))))
        (values (if (fx> added 0) 1 0) added)))))

;; 0.5 / 1.5 (ADR-0073 Planes A & C): 0-ms Deterministic Byte-DFA Jump-Forward +
;; Low-Branching Symbolic Multi-Branch `SpecFrontier` Tree Provider.
;;   - First follows any uniquely-forced `out_degree == 1` chain from `dfa-state`
;;     (`100%` guaranteed acceptance under the contract!).
;;   - Then at the tail state, if `2 <= out_degree <= max-b` (e.g. JSON enum,
;;     boolean, struct key, or OpenAI tool-name choice), fans out ALL legal
;;     non-EOS sibling branches and chases each branch's own forced `out_degree == 1`
;;     suffix chain in ONE coalesced AMX tree verification wave!
(def (propose-symbolic-dfa-tree-frontier! dfa tok (vocab-size : :fixnum)
                                          (dfa-state : :fixnum) (max-w : :fixnum)
                                          (max-b : :fixnum) (eos : :fixnum)
                                          (f : spec-tree-frontier))
  (if (or (not dfa) (not tok) (fx<= vocab-size 0) (fx< dfa-state 0) (fx<= max-w 0))
    (values 0 0)
    (let* ((mw   (fxmin 63 max-w))
           (mb   (fxmax 1 (fxmin 4 max-b)))
           (jbuf (make-s32vector mw 0))
           (meta (make-s32vector 2 0))
           (jk   (emmu-dfa-jump-forward-s32! dfa tok vocab-size dfa-state mw jbuf meta))
           (end-s (s32vector-ref meta 0))
           (hit-eos? (not (fx= (s32vector-ref meta 1) 0)))
           (stem-len (if (and hit-eos? (fx> jk 0)) (fx- jk 1) jk))
           (added 0)
           (tail-node 0))
      ;; Append forced stem under root 0.
      (let slp ((i 0) (par 0))
        (when (fx< i stem-len)
          (let ((nid (spec-tree-atomic-append! f par (s32vector-ref jbuf i))))
            (when (fx> nid 0)
              (set! added (fx+ added 1))
              (set! tail-node nid)
              (slp (fx+ i 1) nid)))))
      ;; If stem did not terminate at EOS and room remains, fan out bounded low-branching DFA states.
      (let ((n-branches (if (fx> added 0) 1 0))
            (rem-d (fx- mw stem-len)))
        (when (and (not hit-eos?) (fx> rem-d 0) (fx>= end-s 0))
          (let* ((bbuf (make-s32vector 16 0))
                 (deg  (emmu-dfa-state-allowed-tokens-s32! dfa tok vocab-size end-s 16 bbuf)))
            (when (and (fx>= deg 2) (fx<= deg 16))
              (when (fx> deg mb)
                (%dp-rank-closed-set-in-place! bbuf deg))
              (let ((b-lim (fxmin deg mb))
                    (b-added 0)
                    (sub-buf (make-s32vector (fxmax 1 (fx- rem-d 1)) 0))
                    (sub-meta (make-s32vector 2 0)))
                (let blp ((b 0))
                  (when (fx< b b-lim)
                    (let ((btok (s32vector-ref bbuf b)))
                      (when (and (fx>= btok 0) (or (fx< eos 0) (not (fx= btok eos))))
                        (let ((bnid (spec-tree-atomic-append! f tail-node btok)))
                          (when (fx> bnid 0)
                            (set! added (fx+ added 1))
                            (set! b-added (fx+ b-added 1))
                            (when (fx> rem-d 1)
                              (let ((ns (emmu-dfa-step-token dfa tok end-s btok)))
                                (when (fx>= ns 0)
                                  (let* ((sk (emmu-dfa-jump-forward-s32!
                                               dfa tok vocab-size ns (fx- rem-d 1) sub-buf sub-meta))
                                         (s-eos? (not (fx= (s32vector-ref sub-meta 1) 0)))
                                         (slen (if (and s-eos? (fx> sk 0)) (fx- sk 1) sk)))
                                    (let flp ((j 0) (p bnid))
                                      (when (fx< j slen)
                                        (let ((cnid (spec-tree-atomic-append! f p (s32vector-ref sub-buf j))))
                                          (when (fx> cnid 0)
                                            (set! added (fx+ added 1))
                                            (flp (fx+ j 1) cnid)))))))))))))
                    (blp (fx+ b 1))))
                (when (fx> b-added 0)
                  (set! n-branches b-added))))))
        (values n-branches added)))))

;; 1. Zero-Alloc 0-ms Warm Lineage Suffix Multi-Branch Tree Provider
;;    gated by Ceiling XXIII Defect M8 cross-branch isolation firewall (ADR-0195).
(def (propose-lineage-tree-frontier-scratch! pool (lkey : :integer)
                                             (hbuf : :s32vector) (hlen : :fixnum)
                                             (max-w : :fixnum) (max-b : :fixnum)
                                             (f : spec-tree-frontier)
                                             (br #f))
  (let* ((mw (fxmax 1 (fxmin 8 max-w)))
         (mb (fxmax 1 (fxmin 4 max-b)))
         (bridge (if (post-bandwidth-live-bridge? br) br (default-post-bandwidth-live-bridge))))
    (if (fx<= hlen 1)
      (values 0 0)
      (let-values (((sidx scratch btoks blens) (%dp-acquire-scratch-slot!)))
        (let ((added 0)
              (nb 0)
              (m8-ep -1))
          (dynamic-wind
            void
            (lambda ()
              (set! m8-ep (post-bandwidth-spec-branch-fork! bridge mb))
              (atomic-fxbox-fetch-add! *dp-lineage-scratch-waves* 1 (memory-order relaxed))
              (when (fx>= m8-ep 0)
                (atomic-fxbox-fetch-add! *dp-m8-branch-waves* 1 (memory-order relaxed)))
              (set! nb (lineage-pool-propose-tree-scratch!
                         pool lkey hbuf hlen mw 2 mb btoks blens scratch))
              (let blp ((b 0))
                (when (fx< b nb)
                  (let ((bl (fxmin mw (u32vector-ref blens b))))
                    (let dlp ((d 0) (par 0))
                      (when (and (fx< d bl) (fx>= par 0))
                        (let ((nid (spec-tree-atomic-append!
                                     f par (s32vector-ref btoks (fx+ (fx* b mw) d)))))
                          (when (fx> nid 0)
                            (set! added (fx+ added 1))
                            (dlp (fx+ d 1) nid))))))
                  (blp (fx+ b 1)))))
            (lambda ()
              (when (fx>= m8-ep 0)
                (post-bandwidth-spec-branch-finish! bridge m8-ep mb (fx> added 0) (fxmax 1 nb)))
              (%dp-release-scratch-slot! sidx)))
          (values (if (fx> added 0) nb 0) added))))))

(def (propose-lineage-tree-frontier! (req : gen-req) (max-w : :fixnum)
                                     (max-b : :fixnum) (f : spec-tree-frontier))
  (let-values (((hbuf hlen) (get-req-history-s32! req)))
    (propose-lineage-tree-frontier-scratch!
      (ensure-lineage-pool!) (req-lineage-key req) hbuf hlen max-w max-b f #f)))

;; Strict 0-ULP Hot-Suffix Salvage over rejected speculative waves via
;; `Std.Algorithms` `+diamond-suffix-salvage` (`reuse-shifted-state?` unconditionally `#f`).
(def (salvage-rejected-spec-suffix-zero-ulp (draft-tokens : :list)
                                            (reject-idx : :fixnum)
                                            (target-tok : :fixnum)
                                            (spine-pos-before : :fixnum)
                                            (anchor-pos : :fixnum)
                                            (max-seq : :fixnum)
                                            (max-graft : :fixnum := 8)
                                            (wave-epoch : :fixnum := 0))
  (let* ((rec  (capture-hot-suffix draft-tokens reject-idx target-tok spine-pos-before wave-epoch))
         (plan (plan-hot-suffix-graft rec anchor-pos max-seq max-graft #t #f 0.95 #f 0)))
    (when (fx> (salvage-graft-plan-draft-steps-saved plan) 0)
      (atomic-fxbox-fetch-add! *dp-hot-suffix-salvages* 1 (memory-order relaxed)))
    plan))

;; 2. Zero-Extra-RAM Cold `SelfSpecTopKTree` Provider (T=1 logits -> K branches x depth D).
;;    - Uses O(1) COW forks (fail-closed `dynamic-wind` restoring `loop_passes` and releasing
;;      all forks on normal exit or exception).
;;    - Depth 1 splits root into exact deterministic top-K tokens (`c-kont-engine-row-topk-s32`).
;;    - Depths 2..max-d run ONE coalesced `B=K` T=1 forward step per level!
(def (propose-self-spec-topk-tree-frontier! eng model bctx seq
                                            (cur-pos : :fixnum) (root-tok : :fixnum)
                                            (max-depth : :fixnum) (max-b : :fixnum)
                                            (eos : :fixnum) (det : :fixnum)
                                            (f : spec-tree-frontier))
  (let* ((orig-passes (c-kont-model-loop-passes model))
         (k-req (fxmax 1 (fxmin 4 max-b)))
         (d-req (fxmax 1 (fxmin 4 max-depth))))
    (if (or (not seq) (fx<= orig-passes 1))
      (values 0 0)
      (let ((root-fork #f)
            (bforks (make-vector k-req #f))
            (bnodes (make-s32vector k-req -1))
            (btoks  (make-s32vector k-req -1))
            (switched? #f)
            (n-branches 0)
            (added 0))
        (dynamic-wind
          void
          (lambda ()
            (set! root-fork (emmu-seq-fork seq))
            (when (and root-fork (not (fx= (c-kont-model-set-loop-passes model 1) 0)))
              (set! switched? #t)
              (c-kont-batch-reset bctx)
              (when (fx>= (c-kont-batch-push-unmasked bctx root-fork cur-pos root-tok) 0)
                (when (fx= (c-kont-engine-batch-exec eng bctx det 3) 1)
                  (let* ((top-ids (make-s32vector k-req -1))
                         (top-pr  (make-f32vector k-req 0.0))
                         (got (engine-row-topk-s32-for-eng! eng 0 k-req top-ids top-pr))
                         (p0  (if (fx> got 0) (f32vector-ref top-pr 0) 0.0))
                         (k-eff (fxmin got (adaptive-topk-branch-k k-req p0 0.30 0.55))))
                    ;; Depth 1: append top-K_eff distinct non-EOS child tokens under root 0.
                    (let ilp ((i 0))
                      (when (fx< i k-eff)
                        (let ((tid (s32vector-ref top-ids i)))
                          (when (and (fx>= tid 0) (or (fx< eos 0) (not (fx= tid eos))))
                            (let ((nid (spec-tree-atomic-append! f 0 tid)))
                              (when (fx> nid 0)
                                (s32vector-set! bnodes n-branches nid)
                                (s32vector-set! btoks n-branches tid)
                                (set! n-branches (fx+ n-branches 1))
                                (set! added (fx+ added 1))))))
                        (ilp (fx+ i 1))))
                    ;; Depths 2..d-req:
                    ;;   - K_eff == 1: expand directly on `root-fork` (ZERO `bforks` 64 MiB SSM copies;
                    ;;     emits pure linear chain routed to Stride-S=4 sparse ring fast path!).
                    ;;   - K_eff >= 2: coalesced B=n-branches greedy expansion via O(1) COW forks.
                    (cond
                      ((fx= n-branches 1)
                       (atomic-fxbox-fetch-add! *dp-adaptive-k1-waves* 1 (memory-order relaxed))
                       (when (fx> d-req 1)
                         (let dlp1 ((d 1) (par (s32vector-ref bnodes 0)) (tok (s32vector-ref btoks 0)))
                           (when (fx< d d-req)
                             (c-kont-batch-reset bctx)
                             (when (and (fx>= (c-kont-batch-push-unmasked bctx root-fork (fx+ cur-pos d) tok) 0)
                                        (fx= (c-kont-engine-batch-exec eng bctx det 1) 1))
                               (let ((nt (c-kont-batch-result-token bctx 0)))
                                 (when (and (fx>= nt 0) (or (fx< eos 0) (not (fx= nt eos))))
                                   (let ((nid (spec-tree-atomic-append! f par nt)))
                                     (when (fx> nid 0)
                                       (set! added (fx+ added 1))
                                       (dlp1 (fx+ d 1) nid nt))))))))))
                      ((and (fx> n-branches 1) (fx> d-req 1))
                       (atomic-fxbox-fetch-add! *dp-adaptive-branch-waves* 1 (memory-order relaxed))
                       (let ((fk-ok? #t))
                         (let flp ((b 0))
                           (when (and fk-ok? (fx< b n-branches))
                             (let ((bf (emmu-seq-fork root-fork)))
                               (if bf
                                 (vector-set! bforks b bf)
                                 (set! fk-ok? #f)))
                             (flp (fx+ b 1))))
                         (when fk-ok?
                           (let ((alive (make-vector n-branches #t))
                                 (slot->b (make-s32vector n-branches 0)))
                             (let dlp ((d 1))
                               (when (fx< d d-req)
                                 (c-kont-batch-reset bctx)
                                 (let ((np 0) (pok? #t))
                                   (let plp ((b 0))
                                     (when (and pok? (fx< b n-branches))
                                       (when (vector-ref alive b)
                                         (if (fx>= (c-kont-batch-push-unmasked
                                                     bctx (vector-ref bforks b)
                                                     (fx+ cur-pos d) (s32vector-ref btoks b))
                                                   0)
                                           (begin
                                             (s32vector-set! slot->b np b)
                                             (set! np (fx+ np 1)))
                                           (set! pok? #f)))
                                       (plp (fx+ b 1))))
                                   (when (and pok? (fx> np 0)
                                              (fx= (c-kont-engine-batch-exec eng bctx det 1) np))
                                     (let rlp ((sl 0))
                                       (when (fx< sl np)
                                         (let* ((b (s32vector-ref slot->b sl))
                                                (nt (c-kont-batch-result-token bctx sl)))
                                           (if (or (fx< nt 0) (and (fx>= eos 0) (fx= nt eos)))
                                             (vector-set! alive b #f)
                                             (let ((nid (spec-tree-atomic-append!
                                                          f (s32vector-ref bnodes b) nt)))
                                               (if (fx> nid 0)
                                                 (begin
                                                   (s32vector-set! bnodes b nid)
                                                   (s32vector-set! btoks b nt)
                                                   (set! added (fx+ added 1)))
                                                 (vector-set! alive b #f)))))
                                         (rlp (fx+ sl 1))))
                                     (dlp (fx+ d 1))))))))))))))))
          (lambda ()
            (when switched?
              (c-kont-model-set-loop-passes model orig-passes))
            (let cl ((b 0))
              (when (fx< b k-req)
                (let ((bf (vector-ref bforks b)))
                  (when bf
                    (emmu-seq-release-all! bf)
                    (vector-set! bforks b #f)))
                (cl (fx+ b 1))))
            (when root-fork
              (emmu-seq-release-all! root-fork)
              (set! root-fork #f))))
        (values n-branches added)))))

;; Post-Bandwidth Dual-Constraint 120Hz VSync Tree-Width Clamp (`W <= 16`, `<= 1500 us`).
(def (draft-provider-vsync-width-cap (req-w : :fixnum) (per-tok-us : :fixnum := 90)) => :fixnum
  (if (fx<= req-w 0)
    0
    (vsync-tree-width-clamp req-w (fxmax 1 per-tok-us))))

;; Canonical pluggable provider chain (Step2DraftProviderMixedDepthMoe.lean Thm 1,
;; Post-Bandwidth ADR-0192 VSync-clamped `W <= 16`):
;;   Symbolic-DFA (Tier 0) -> LineageSuffix (Tier 1) -> External/MTP -> SelfSpecTopKTree -> root-only.
;; Returns `(values frontier n-branches exact-drafted-nodes provider-id)`.
(def (draft-provider-propose-frontier! (st : server-state) (req : gen-req)
                                       (cur-pos : :fixnum) (max-w0 : :fixnum)
                                       (eos : :fixnum) (det : :fixnum)
                                       (max-b : :fixnum := 3))
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((max-w (draft-provider-vsync-width-cap max-w0 90))
           (cap (fxmin +spec-tree-max-nodes+ (fxmax 2 (fx+ 1 (fx* max-b max-w)))))
           (f (create-spec-tree-frontier r.last-tok cap))
           (V (if s.model (c-kont-model-vocab-size s.model) 0)))
      ;; Tier 0.5 / 1.5 (ADR-0073 Planes A & C): 0-ms Symbolic Byte-DFA Jump-Forward & Fan-Out Tree
      (let-values (((nb-d dr-d)
                    (if (and r.dfa s.tok (fx> V 0) (fx>= r.dfa-state 0))
                      (propose-symbolic-dfa-tree-frontier!
                        r.dfa s.tok V r.dfa-state max-w max-b eos f)
                      (values 0 0))))
        (if (fx> dr-d 0)
          (begin
            (atomic-fxbox-fetch-add! *dp-symbolic-dfa-hits* 1 (memory-order relaxed))
            (atomic-fxbox-fetch-add! *dp-symbolic-dfa-tokens* dr-d (memory-order relaxed))
            (atomic-fxbox-fetch-add! *dp-drafted-nodes* dr-d (memory-order relaxed))
            (%fire-frontier-lookahead! f dr-d 'symbolic-dfa-jump-forward)
            (values f nb-d dr-d 'symbolic-dfa-jump-forward))
          ;; Tier 1: 0-ms Warm Lineage Suffix Tree
          (let-values (((nb-l dr-l) (propose-lineage-tree-frontier! req max-w max-b f)))
            (if (fx> dr-l 0)
              (begin
                (atomic-fxbox-fetch-add! *dp-lineage-hits* 1 (memory-order relaxed))
                (atomic-fxbox-fetch-add! *dp-drafted-nodes* dr-l (memory-order relaxed))
                (%fire-frontier-lookahead! f dr-l 'lineage)
                (values f nb-l dr-l 'lineage))
              ;; Tier 2: Pluggable ExternalTinyDraft / native MTPHead
              (let ((ext (active-external-draft-provider)))
                (let-values (((nb-e dr-e)
                              (if ext
                                (using (ep ext :- draft-provider)
                                  (ep.propose-fn st req cur-pos max-w max-b f))
                                (values 0 0))))
                  (if (fx> dr-e 0)
                    (begin
                      (atomic-fxbox-fetch-add! *dp-external-hits* 1 (memory-order relaxed))
                      (atomic-fxbox-fetch-add! *dp-drafted-nodes* dr-e (memory-order relaxed))
                      (let ((eid (using (ep ext :- draft-provider) ep.id)))
                        (%fire-frontier-lookahead! f dr-e eid)
                        (values f nb-e dr-e eid)))
                    ;; Tier 2b: Native zero-extra-RAM `MTPHead` forward projector (`mtp.*`).
                    (let-values (((nb-m dr-m)
                                  (if (and (fx> max-w 0)
                                           (fx= (model-has-mtp-head s.model) 1))
                                    (propose-mtp-head-frontier! s.model r.last-tok max-w eos f)
                                    (values 0 0))))
                      (if (fx> dr-m 0)
                        (begin
                          (atomic-fxbox-fetch-add! *dp-mtp-hits* 1 (memory-order relaxed))
                          (atomic-fxbox-fetch-add! *dp-drafted-nodes* dr-m (memory-order relaxed))
                          (%fire-frontier-lookahead! f dr-m 'mtp-head)
                          (values f nb-m dr-m 'mtp-head))
                        ;; Tier 3: Cold zero-extra-RAM SelfSpecTopKTree (only when room >= 1 & Looped T > 1)
                        (let-values (((nb-t dr-t)
                                      (if (and (fx> max-w 0)
                                               (fx> (c-kont-model-loop-passes s.model) 1)
                                               ;; Guard decoupled SSM slot headroom before forking K branches
                                               (or (fx= (c-kont-model-ssm-decoupled s.model) 0)
                                                   (fx>= (fx- (emmu-arena-ssm-capacity s.arena)
                                                              (emmu-arena-ssm-live-slots s.arena))
                                                         (fx+ 1 max-b))))
                                        (propose-self-spec-topk-tree-frontier!
                                          s.engine s.model s.bctx r.seq cur-pos r.last-tok
                                          (fxmin 3 max-w) max-b eos det f)
                                        (values 0 0))))
                          (if (fx> dr-t 0)
                            (begin
                              (atomic-fxbox-fetch-add! *dp-topk-tree-hits* 1 (memory-order relaxed))
                              (atomic-fxbox-fetch-add! *dp-drafted-nodes* dr-t (memory-order relaxed))
                              (%fire-frontier-lookahead! f dr-t 'self-spec-topk-tree)
                              (values f nb-t dr-t 'self-spec-topk-tree))
                            (begin
                              (when (and (not r.dfa)
                                         (draft-provider-cold-novelty-bypass? #f #f 0))
                                (atomic-fxbox-fetch-add! *dp-cold-novelty-bypasses* 1 (memory-order relaxed)))
                              (atomic-fxbox-fetch-add! *dp-root-fallbacks* 1 (memory-order relaxed))
                              (values f 0 0 'root-only))))))))))))))))

(def (draft-provider-telemetry)
  (let ((ext (active-external-draft-provider)))
    (hash ("hot_path_wired"        #t)
          ("symbolic_dfa_hits"     (atomic-fxbox-ref *dp-symbolic-dfa-hits* (memory-order acquire)))
          ("symbolic_dfa_tokens"   (atomic-fxbox-ref *dp-symbolic-dfa-tokens* (memory-order acquire)))
          ("lineage_hits"          (atomic-fxbox-ref *dp-lineage-hits* (memory-order acquire)))
          ("external_hits"         (atomic-fxbox-ref *dp-external-hits* (memory-order acquire)))
          ("mtp_hits"              (atomic-fxbox-ref *dp-mtp-hits* (memory-order acquire)))
          ("topk_tree_hits"        (atomic-fxbox-ref *dp-topk-tree-hits* (memory-order acquire)))
          ("adaptive_k1_waves"     (atomic-fxbox-ref *dp-adaptive-k1-waves* (memory-order acquire)))
          ("adaptive_branch_waves" (atomic-fxbox-ref *dp-adaptive-branch-waves* (memory-order acquire)))
          ("root_only_fallbacks"   (atomic-fxbox-ref *dp-root-fallbacks* (memory-order acquire)))
          ("total_drafted_nodes"   (atomic-fxbox-ref *dp-drafted-nodes* (memory-order acquire)))
          ("lookahead_hook_fires"  (atomic-fxbox-ref *dp-lookahead-fires* (memory-order acquire)))
          ("lineage_scratch_waves" (atomic-fxbox-ref *dp-lineage-scratch-waves* (memory-order acquire)))
          ("m8_branch_waves"       (atomic-fxbox-ref *dp-m8-branch-waves* (memory-order acquire)))
          ("hot_suffix_salvages"   (atomic-fxbox-ref *dp-hot-suffix-salvages* (memory-order acquire)))
          ("closed_set_l2_hits"    (atomic-fxbox-ref *dp-closed-set-l2-hits* (memory-order acquire)))
          ("cold_novelty_bypasses" (atomic-fxbox-ref *dp-cold-novelty-bypasses* (memory-order acquire)))
          ("external_registered"   (if ext (symbol->string (draft-provider-id (:- ext draft-provider))) #f)))))
