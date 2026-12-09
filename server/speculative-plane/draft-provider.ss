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
        :tao3k/kontinuum/runtime/decode/speculative-draft-engine
        :tao3k/kontinuum/std/algorithms/lineage-pool
        :tao3k/kontinuum/server/scheduler-plane/serve-types
        :tao3k/kontinuum/server/scheduler-plane/post-bandwidth-live-bridge
        :tao3k/kontinuum/server/speculative-plane/spec-pipeline
        :tao3k/kontinuum/server/speculative-plane/spec-tree-actors)

(export (struct-out draft-provider)
        default-spec-draft-coordinator
        register-external-draft-provider!
        register-external-draft-provider-with-gen!
        unregister-external-draft-provider!
        unregister-external-draft-provider-if-gen!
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

;; Single authoritative DecodeEngine speculative draft coordinator instance.
(def *default-spec-draft-coordinator* (create-speculative-draft-coordinator))

(def (default-spec-draft-coordinator) => speculative-draft-coordinator
  *default-spec-draft-coordinator*)

(def (draft-provider-observe-verified-token! (tok-id : :fixnum)
                                             (proposed-hit? : :boolean := #f)
                                             (was-closed-set-try? : :boolean := #f)) => :void
  (spec-draft-observe-verified-token!
    *default-spec-draft-coordinator* tok-id proposed-hit? was-closed-set-try?))

(def (draft-provider-cold-novelty-bypass? (has-dfa? : :boolean)
                                          (fingerprint-known? : :boolean)
                                          (recent-nsr-pct : :fixnum)) => :boolean
  (spec-draft-cold-novelty-bypass? has-dfa? fingerprint-known? recent-nsr-pct))

(def (%dp-rank-closed-set-in-place! (bbuf : :s32vector) (deg : :fixnum)) => :boolean
  (spec-draft-rank-closed-set-in-place! *default-spec-draft-coordinator* bbuf deg))

(def (register-external-draft-provider-with-gen! (prov : draft-provider)) => :fixnum
  (spec-draft-register-external-provider! *default-spec-draft-coordinator* prov))

(def (register-external-draft-provider! (prov : draft-provider)) => :void
  (spec-draft-register-external-provider! *default-spec-draft-coordinator* prov)
  (void))

(def (unregister-external-draft-provider-if-gen! (expected-gen : :fixnum)) => :boolean
  (spec-draft-unregister-external-provider! *default-spec-draft-coordinator* expected-gen))

(def (unregister-external-draft-provider!) => :void
  (spec-draft-unregister-external-provider! *default-spec-draft-coordinator* -1)
  (void))

(def (active-external-draft-provider)
  (spec-draft-active-external-provider *default-spec-draft-coordinator*))

(def (register-frontier-lookahead-hook! (fn : :procedure)) => :void
  (spec-draft-register-lookahead-hook! *default-spec-draft-coordinator* fn)
  (void))

(def (unregister-frontier-lookahead-hook!) => :void
  (spec-draft-unregister-lookahead-hook! *default-spec-draft-coordinator*))

(def (%fire-frontier-lookahead! (f : spec-tree-frontier) (drafted : :fixnum) (prov-id : :symbol)) => :void
  (spec-draft-fire-lookahead! *default-spec-draft-coordinator* f drafted prov-id))

(def (reset-draft-provider-metrics!) => :void
  (spec-draft-reset-metrics! *default-spec-draft-coordinator*))

(def (adaptive-topk-branch-k (max-b : :fixnum) (p0 : :flonum)
                             (p-mid : :flonum := 0.30) (p-hi : :flonum := 0.55))
  => :fixnum
  (spec-draft-adaptive-topk-branch-k max-b p0 p-mid p-hi))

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
      (spec-draft-with-scratch-slot *default-spec-draft-coordinator*
        (lambda (scratch btoks blens)
        (let ((added 0)
              (nb 0)
              (m8-ep -1))
          (dynamic-wind
            void
            (lambda ()
              (set! m8-ep (post-bandwidth-spec-branch-fork! bridge mb))
              (spec-draft-record-metric! *default-spec-draft-coordinator* 'lineage-scratch-waves 1)
              (when (fx>= m8-ep 0)
                (spec-draft-record-metric! *default-spec-draft-coordinator* 'isolation-branch-waves 1))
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
              (void)))
          (values (if (fx> added 0) nb 0) added)))))))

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
  (spec-draft-salvage-rejected-suffix-zero-ulp
    *default-spec-draft-coordinator*
    draft-tokens reject-idx target-tok spine-pos-before anchor-pos max-seq max-graft wave-epoch))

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
                       (spec-draft-record-metric! *default-spec-draft-coordinator* 'adaptive-k1-waves 1)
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
                       (spec-draft-record-metric! *default-spec-draft-coordinator* 'adaptive-branch-waves 1)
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

(def (draft-provider-vsync-width-cap (req-w : :fixnum) (per-tok-us : :fixnum := 90)) => :fixnum
  (spec-draft-vsync-width-cap req-w per-tok-us))

;; Priority-ordered frontier provider chain delegating registry & telemetry to
;; single-authority `runtime/decode/speculative-draft-engine`.
(def (draft-provider-propose-frontier! (st : server-state) (req : gen-req)
                                       (cur-pos : :fixnum) (max-w0 : :fixnum)
                                       (eos : :fixnum) (det : :fixnum)
                                       (max-b : :fixnum := 3))
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((coord *default-spec-draft-coordinator*)
           (max-w (draft-provider-vsync-width-cap max-w0 90))
           (cap (fxmin +spec-tree-max-nodes+ (fxmax 2 (fx+ 1 (fx* max-b max-w)))))
           (f (create-spec-tree-frontier r.last-tok cap))
           (V (if s.model (c-kont-model-vocab-size s.model) 0)))
      ;; Tier 0.5 / 1.5: 0-ms Symbolic Byte-DFA Jump-Forward & Fan-Out Tree
      (let-values (((nb-d dr-d)
                    (if (and r.dfa s.tok (fx> V 0) (fx>= r.dfa-state 0))
                      (propose-symbolic-dfa-tree-frontier!
                        r.dfa s.tok V r.dfa-state max-w max-b eos f)
                      (values 0 0))))
        (if (fx> dr-d 0)
          (begin
            (spec-draft-record-metric! coord 'symbolic-dfa-hits 1)
            (spec-draft-record-metric! coord 'symbolic-dfa-tokens dr-d)
            (spec-draft-record-metric! coord 'drafted-nodes dr-d)
            (%fire-frontier-lookahead! f dr-d 'symbolic-dfa-jump-forward)
            (values f nb-d dr-d 'symbolic-dfa-jump-forward))
          ;; Tier 1: 0-ms Warm Lineage Suffix Tree
          (let-values (((nb-l dr-l) (propose-lineage-tree-frontier! req max-w max-b f)))
            (if (fx> dr-l 0)
              (begin
                (spec-draft-record-metric! coord 'lineage-hits 1)
                (spec-draft-record-metric! coord 'drafted-nodes dr-l)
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
                      (spec-draft-record-metric! coord 'external-hits 1)
                      (spec-draft-record-metric! coord 'drafted-nodes dr-e)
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
                          (spec-draft-record-metric! coord 'mtp-hits 1)
                          (spec-draft-record-metric! coord 'drafted-nodes dr-m)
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
                              (spec-draft-record-metric! coord 'topk-tree-hits 1)
                              (spec-draft-record-metric! coord 'drafted-nodes dr-t)
                              (%fire-frontier-lookahead! f dr-t 'self-spec-topk-tree)
                              (values f nb-t dr-t 'self-spec-topk-tree))
                            (begin
                              (when (and (not r.dfa)
                                         (draft-provider-cold-novelty-bypass? #f #f 0))
                                (spec-draft-record-metric! coord 'cold-novelty-bypasses 1))
                              (spec-draft-record-metric! coord 'root-fallbacks 1)
                              (values f 0 0 'root-only))))))))))))))))

(def (draft-provider-telemetry)
  (spec-draft-telemetry *default-spec-draft-coordinator*))
