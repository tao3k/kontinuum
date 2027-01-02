;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage XXI-2 + 54.02 Shannon Predictive Entropy Law: Pluggable `DraftProvider`
;;; Chain Outputting Unified `SpecFrontier` Trees (`server/scheduler-plane/features/speculative-cascade/draft-provider.ss`).
;;;
;;; Priority-ordered provider chain under Core First Law (`54.02`):
;;;   0.5. `SymbolicDFA`       (0 ms Byte-DFA / `gerbil-parser` deterministic spans)
;;;   1.   `LineageSuffix`     (0 ms warm 16K prefix-trie suffix/n-gram multi-branch tree)
;;;   2.   Endogenous Drafter  (pluggable lightweight frontier proposer such as 1-Layer
;;;                             EAGLE-3 or native zero-extra-RAM `mtp.*` head)
;;;   3.   `root-only` (`B*=1`) clean fallback under high conditional entropy `H_t > 3.5` bits
;;;        (co-resident external draft models and full-depth serial `SelfSpecTopKTree`
;;;        were permanently purged under `54.02` Theorem 16 Maxwell's Demon).
;;;
;;; Exact draft accounting invariant (`Step2DraftProviderMixedDepthMoe.lean` Thm 1,
;;; closes BUG E): returns exact `(values frontier n-branches drafted-nodes provider-id)`
;;; where `drafted-nodes = max(0, committed-nodes - 1)` (`0` on root-only fallback).
;;;
;;; Typed AOT hot-path module (consumes POO-lowered snapshots): ZERO `Any`/`:t`, ZERO `(thread-sleep!`.

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-wave-runtime :std/sync/atomic
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/epistemic-collapse/speculative-draft-engine
        :tao3k/kontinuum/std/algorithms/lineage-pool
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/residency/features/epistemic-serving/serving
        :tao3k/kontinuum/server/wire/spec-pipeline
        :tao3k/kontinuum/runtime/residency/features/spec-tree-actors/actors)

(export (struct-out draft-provider)
        default-spec-draft-coordinator
        register-endogenous-draft-provider!
        register-endogenous-draft-provider-with-gen!
        unregister-endogenous-draft-provider!
        unregister-endogenous-draft-provider-if-gen!
        active-endogenous-draft-provider
        register-frontier-lookahead-hook!
        unregister-frontier-lookahead-hook!
        adaptive-topk-branch-k
        propose-symbolic-dfa-tree-frontier!
        propose-lineage-tree-frontier!
        propose-lineage-tree-frontier-scratch!
        salvage-rejected-spec-suffix-zero-ulp
        propose-mtp-head-frontier!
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

(def (register-endogenous-draft-provider-with-gen! (prov : draft-provider)) => :fixnum
  (spec-draft-register-endogenous-provider! *default-spec-draft-coordinator* prov))

(def (register-endogenous-draft-provider! (prov : draft-provider)) => :void
  (spec-draft-register-endogenous-provider! *default-spec-draft-coordinator* prov)
  (void))

(def (unregister-endogenous-draft-provider-if-gen! (expected-gen : :fixnum)) => :boolean
  (spec-draft-unregister-endogenous-provider! *default-spec-draft-coordinator* expected-gen))

(def (unregister-endogenous-draft-provider!) => :void
  (spec-draft-unregister-endogenous-provider! *default-spec-draft-coordinator* -1)
  (void))

(def (active-endogenous-draft-provider)
  (spec-draft-active-endogenous-provider *default-spec-draft-coordinator*))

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
;;    gated by the cross-branch isolation firewall (ADR-0195).
(def (propose-lineage-tree-frontier-scratch! pool (lkey : :integer)
                                             (hbuf : :s32vector) (hlen : :fixnum)
                                             (max-w : :fixnum) (max-b : :fixnum)
                                             (f : spec-tree-frontier)
                                             (br #f))
  (let* ((mw (fxmax 1 (fxmin 8 max-w)))
         (mb (fxmax 1 (fxmin 4 max-b)))
         (bridge (if (epistemic-bridge? br) br (default-epistemic-bridge))))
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
              (set! m8-ep (epistemic-spec-branch-fork! bridge mb))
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
                (epistemic-spec-branch-finish! bridge m8-ep mb (fx> added 0) (fxmax 1 nb)))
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

(def (draft-provider-vsync-width-cap (req-w : :fixnum) (per-tok-us : :fixnum := 90)) => :fixnum
  (spec-draft-vsync-width-cap req-w per-tok-us))

;; Priority-ordered frontier provider chain delegating registry & telemetry to
;; single-authority `runtime/epistemic-collapse/speculative-draft-engine`.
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
              ;; Tier 2: Pluggable endogenous frontier proposer (e.g. 1-Layer EAGLE-3) / native MTPHead
              (let ((endog (active-endogenous-draft-provider)))
                (let-values (((nb-e dr-e)
                              (if endog
                                (using (ep endog :- draft-provider)
                                  (ep.propose-fn st req cur-pos max-w max-b f))
                                (values 0 0))))
                  (if (fx> dr-e 0)
                    (begin
                      (spec-draft-record-metric! coord 'endogenous-hits 1)
                      (spec-draft-record-metric! coord 'drafted-nodes dr-e)
                      (let ((eid (using (ep endog :- draft-provider) ep.id)))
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
                        ;; Tier 3 (`54.02` Law 0): High-surprisal cold prose gates cleanly to B*=1 root-only.
                        (begin
                          (when (and (not r.dfa)
                                     (draft-provider-cold-novelty-bypass? #f #f 0))
                            (spec-draft-record-metric! coord 'cold-novelty-bypasses 1))
                          (spec-draft-record-metric! coord 'root-fallbacks 1)
                          (values f 0 0 'root-only))))))))))))))

(def (draft-provider-telemetry)
  (spec-draft-telemetry *default-spec-draft-coordinator*))
