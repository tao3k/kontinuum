;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .@ .call)
        (only-in :tao3k/kontinuum/profiles/inference/epistemic-collapse-think-oopp current-epistemic-collapse-think-oopp-spec)
        (only-in :tao3k/kontinuum/runtime/config/active-snapshot active-headroom-mtp-rollout-cap)
        :tao3k/kontinuum/std/contracts/objects
        (prefix-in :tao3k/kontinuum/std/decoding/objects dec.)
        (only-in :tao3k/kontinuum/std/decoding/funcs apply-feature-law project-feature-graph-overrides)
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver? pre-wired-expert-slab-driver-for-prog pre-wired-expert-slab-driver-cert-kind
                 pre-wired-expert-slab-driver-inram-strided? pre-wired-expert-slab-driver-split-ind-batch-ready?
                 pre-wired-expert-slab-driver-split-ind-batch-1cb-hits pre-wired-expert-slab-driver-split-ind-batch-sb-compiles
                 pre-wired-expert-slab-driver-split-ind-sb-misses pre-wired-expert-slab-driver-handoff-ops
                 pre-wired-expert-slab-driver-maybe-midturn-promote!
                 pre-wired-expert-slab-driver-pool pre-wired-expert-slab-driver-staging
                 pre-wired-expert-slab-driver-live-entropy-mbits pre-wired-expert-slab-driver-res-mass-floor-q16)
        (only-in :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool pre-wired-pool-state pre-wired-pool-state? pre-wired-pool-state-cap-per-layer pre-wired-pool-state-n-experts pre-wired-pool-state-top-k)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/coexistent-spacetime-policy sc3-speculative-union-cap)
        (only-in :tao3k/kontinuum/runtime/wavefront/expert-slab-split-ind-assemble current-split-ind-sc3-ucap)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-transient-staging pre-wired-transient-staging? pre-wired-transient-layer-live-hot)
        (only-in :tao3k/kontinuum/runtime/wavefront/wavefront-residency-algebra ect-moe-cold-probe-batch-cap)
        "../../cegar-early-exit-driver.ss"
        :tao3k/kontinuum/runtime/wavefront/moe-certified-sparse-driver
        (only-in "../../eagle-keg3-codec.ss" eagle-hidden-taps-vocab-size eagle-hidden-taps-lm-dtype)
        "../../eagle-tree-draft-engine.ss"
        (only-in "../../dflash-config-and-taps.ss" dflash-aligned-verify-cap)
        (only-in "../../dflash-governance-policy.ss" lmhead-shortlist-cert-admissible? dflash-shortlist-prewarm-admissible? dflash-b1-t1-calibration-mode)
        "../../dflash-block-drafter.ss" "../../speculative-roi-gate.ss" "../../trace-jit-wave-coupling.ss" "../../epistemic-context-wave-coupling.ss"
        "../structural-grammar/types.ss" "../structural-grammar/engine.ss" "../structural-grammar/streaming-ast-drafter.ss"
        (only-in "../structural-grammar/core-ir.ss" soft-shadow-bypass-dflash-admissible?)
        "types.ss" "engine.ss" "device-driver.ss" "draft-federation-arbiter.ss" "collapse-frontier-cache.ss" "suffix-tree-drafter.ss"
        (only-in "decode-optimality-policy.ss" shannon-bpat-cjk-trace-jit-preempts-dflash?)
        "./tree-grammar-session.ss")

(export
  +mb-pool-max-branches+ +mb-pool-max-chain+ +mb-pool-default-cap+ (struct-out multi-branch-draft-pool)
  create-multi-branch-draft-pool mb-pool-reset! mb-pool-seed-tokens! mb-pool-observe-token! mb-pool-observe-pair!
  mb-pool-query-trigram mb-pool-query-bigram-branches mb-pool-stats jacobi-build-multibranch-tree-v!
  mtp-effective-verify-cap mtp-overram-verify-cap mtp-overram-b2-turn-admissible? overram-wave-roi-cold? mtp-effective-roi-cold?
  (struct-out epistemic-wave-session) create-epistemic-wave-session pb-session-reset! pb-session-begin-turn!
  pb-session-seed-tokens! pb-session-seed-tokens-async! pb-session-await-seed! pb-session-seed-sig-matches? pb-session-seed-delta-tokens!
  pb-session-attach-grammar! pb-session-attach-streaming-ast! pb-session-attach-eagle! pb-session-attach-dflash! pb-session-attach-trace-jit!
  pb-session-attach-epistemic-context! pb-session-attach-entropy-sync! pb-session-attach-b1-prepare! pb-session-set-pre-multi-token-hook! pb-session-flush! pb-session-discard-pending-r1!
  pb-session-try-r0-cst-reuse! pb-session-step! pb-session-stats b1-isolated-wave-us EpistemicWaveDriver.)

(def (pb-session-step! (sess : epistemic-wave-session)
                       (cur-tok : :fixnum)
                       (out-accepted : :s32vector)
                       (max-emit : :fixnum := 32))
  (using (s sess :- epistemic-wave-session)
    (let* ((d       s.jdrv)
           (prog    (jacobi-device-driver-prog d))
           (tenc    (jacobi-device-driver-tenc d))
           (has-r?  (jacobi-device-driver-has-rec? d))
           (has-m?  (jacobi-device-driver-has-moe? d))
           (pos0    (gpu-prog-pos prog))
           (max-seq (gpu-prog-max-seq prog))
           (room    (fxmax 1 (fxmin max-emit (fxmin (s32vector-length out-accepted) (fx- max-seq pos0)))))
           ;; Silicon Pareto-optimal tree verification ceiling ():
           ;; - Over-RAM MoE (`has-m? && over-m?`): BPAT-optimal narrow batch `<= 3` (`4` on streak >= 2)
           ;;   avoiding `5x` GEMV / multi-expert miss blowup at `B = 7..8`
           ;; - In-RAM GDN (`has-r?`) / MoE (`has-m?`): `8 -> 16` at `streak >= 2`
           ;; - Dense pure-attention AMX: `<= 32`
           (pdrv-w      (and prog (pre-wired-expert-slab-driver-for-prog prog)))
           (over-m?     (and (pre-wired-expert-slab-driver? pdrv-w)
                             (not (pre-wired-expert-slab-driver-inram-strided? pdrv-w))))
           (hw-wave-cap (cond
                          ((and has-m? over-m?) (if (fx>= s.accept-streak 2) 4 3))
                          (has-r? (if (fx>= s.accept-streak 2) 16 8))
                          (has-m? (if (fx>= s.accept-streak 2) 16 8))
                          (else 32)))
           (wave-cap    (fxmin hw-wave-cap room))
           (ring    (multi-branch-draft-pool-ring s.mb-pool))
           (rlen    (multi-branch-draft-pool-ring-len s.mb-pool))
           (tlen    (if (and (fx> rlen 0) (fx= (s32vector-ref ring (fx- rlen 1)) cur-tok))
                      (fx- rlen 1) rlen))
           (t0      (%now-us)))
      ;; Regime 1: `R1` Hard-Certified Zero-DRAM Forced Stride (optionally fused
      ;; with a speculative suffix-tree tail in ONE single GPU wave!).
      (let ((r1-k (if (and s.grammar-opt s.grammar-hard-r1? (fx> room 1))
                    (fxmax 0 (fxmin (fxmin 63 (fx- room 1))
                                    (:- (StructuralGrammarOracleIface-probe-forced-span!
                                          s.grammar-opt cur-tok s.r1-probe-buf 63)
                                        :fixnum)))
                    0)))
        (if (fx> r1-k 0)
          (begin
            ;; Gap G5 Canonical Flush Order: `Tail -> R1-Lazy-Sync -> Wave`!
            (pb-session-flush! s)
            (let-values (((fn spec-n br-n)
                          (if (and (fx< r1-k room) (fx< (fx+ 1 r1-k) wave-cap))
                            (build-fused-r1-suffix-tree!
                              s.suffix-drv ring tlen cur-tok s.r1-probe-buf r1-k
                              s.v-toks-buf s.v-pars-buf wave-cap has-r?)
                            (values 0 0 0))))
              (if (fx> spec-n 0)
                ;; Fused single-wave `R1` forced prefix + speculative suffix tree!
                (let-values (((n-acc nanf _jn _drops)
                              (jacobi-device-exec-wave! d s.v-toks-buf s.v-pars-buf fn out-accepted 0 wave-cap r1-k)))
                  (if (or (fx<= n-acc 0) (fx> nanf 0))
                    (values 0 1 'r1-fused-error)
                    (begin
                      (when s.dflash-opt
                        (let ((acc (emmu-kv-tree-state-acc-nodes (jacobi-device-driver-kv-tree d)))
                              (nxt-anc (if (fx> n-acc 0) (s32vector-ref out-accepted (fx- n-acc 1)) -1)))
                          (dflash-engine-commit-wave! s.dflash-opt n-acc acc nxt-anc)))
                      (%pb-record-emitted! s cur-tok out-accepted n-acc)
                      (set! s.r1-hard-waves (fx+ s.r1-hard-waves 1))
                      (set! s.r1-forced-tokens (fx+ s.r1-forced-tokens r1-k))
                      (set! s.r1-fused-waves (fx+ s.r1-fused-waves 1))
                      (set! s.r1-fused-spec-bonus (fx+ s.r1-fused-spec-bonus (fxmax 0 (fx- n-acc (fx+ r1-k 1)))))
                      (when (fx> br-n 0) (set! s.tree-branch-waves (fx+ s.tree-branch-waves 1)))
                      (when (jacobi-device-driver-last-wave-ncmp? d) (set! s.tree-branch-wins (fx+ s.tree-branch-wins 1)))
                      (set! s.total-waves (fx+ s.total-waves 1))
                      (set! s.total-tokens (fx+ s.total-tokens n-acc))
                      (values n-acc 0 'r1-fused-tree))))
                ;; Coalesce ALL consecutive R1 forced segments (e.g. `":` + `"` LCP, or
                ;; pending enum remainder + trailing schema keys `,"backend":...}`) in pure
                ;; CPU (`< 0.01 ms`) before ONE `gpu-prog-sync-forced-span!` + GPU shortlist!
                (begin
                  (s32vector-set! s.r1-sync-buf 0 cur-tok)
                  (let* ((tot-k
                           (let lp-r1 ((acc-k 0) (seg-k r1-k))
                             (do ((i 0 (fx+ i 1))) ((fx>= i seg-k))
                               (let ((ft (s32vector-ref s.r1-probe-buf i)))
                                 (s32vector-set! s.r1-sync-buf (fx+ acc-k (fx+ i 1)) ft)
                                 (s32vector-set! out-accepted (fx+ acc-k i) ft)
                                 (when s.grammar-opt (StructuralGrammarOracleIface-advance-token! s.grammar-opt ft))))
                             (let* ((nk   (fx+ acc-k seg-k))
                                    (remk (fxmin (fx- 63 nk) (fx- room nk)))
                                    (last-ft (s32vector-ref s.r1-probe-buf (fx- seg-k 1)))
                                    (k2   (if (and s.grammar-opt (fx> remk 0))
                                            (fxmax 0 (fxmin remk
                                                            (:- (StructuralGrammarOracleIface-probe-forced-span!
                                                                  s.grammar-opt last-ft s.r1-probe-buf remk)
                                                                :fixnum)))
                                            0)))
                               (if (fx> k2 0) (lp-r1 nk k2) nk))))
                         (acc-done? (and s.grammar-raw-opt (lr-structural-oracle-accepted? s.grammar-raw-opt)))
                         (want-lm?  (and (fx< tot-k room) (not acc-done?)))
                         (sync-n    (if want-lm? (fx+ tot-k 1) tot-k))
                         (lazy-done? (and (not want-lm?) acc-done?))
                         (n-cl      (if (and want-lm? s.grammar-raw-opt (fx>= s.r1-mask-buf-id 0))
                                      (lr-structural-oracle-probe-strict-closed-set! s.grammar-raw-opt s.r1-closed-s32 64)
                                      0))
                         (nt        (cond
                                      (lazy-done?
                                       (set! s.pending-r1-len sync-n)
                                       0)
                                      ((fx> n-cl 0)
                                       (%pb-upload-r1-shortlist! s prog n-cl)
                                       (set! s.r1-closed-masked-steps (fx+ s.r1-closed-masked-steps 1))
                                       (dynamic-wind
                                         (lambda () (graph-tape-set-shortlist! tenc s.r1-mask-buf-id n-cl))
                                         (lambda () (gpu-prog-sync-forced-span! prog tenc s.r1-sync-buf sync-n 1))
                                         (lambda () (graph-tape-clear-shortlist! tenc))))
                                      (else
                                       (gpu-prog-sync-forced-span! prog tenc s.r1-sync-buf sync-n (if want-lm? 1 0))))))
                    (if (fx< nt 0)
                      (values 0 1 'r1-error)
                      (let* ((n-em (if want-lm? (fx+ tot-k 1) tot-k))
                             (w-us (flmax 1.0 (fl- (%now-us) t0))))
                        (when want-lm? (s32vector-set! out-accepted tot-k nt))
                        (when s.eagle-opt
                          (if lazy-done? (eagle-engine-invalidate-taps! s.eagle-opt)
                            (eagle-engine-set-win-slot! s.eagle-opt (if (fx<= sync-n +eagle-max-tap-rows+) (fx- sync-n 1) 0))))
                        (when (and s.dflash-opt (not lazy-done?))
                          (dflash-engine-sync-prefill-context! s.dflash-opt))
                        (%pb-record-emitted! s cur-tok out-accepted n-em tot-k)
                        (jacobi-device-observe-external-tokens! d cur-tok out-accepted n-em w-us)
                        (entropy-governor-observe-wave!
                          s.entropy-gov sync-n n-em (fl/ w-us 1000.0) 0.0 (if lazy-done? 0.0 -1.0))
                        (set! s.r1-hard-waves (fx+ s.r1-hard-waves 1))
                        (set! s.r1-forced-tokens (fx+ s.r1-forced-tokens tot-k))
                        (set! s.total-waves (fx+ s.total-waves 1))
                        (set! s.total-tokens (fx+ s.total-tokens n-em))
                        (values n-em 0 (cond (lazy-done? 'r1-forced-lazy)
                                             ((fx> n-cl 0) 'r1-forced-shortlist)
                                             (else 'r1-forced))))))))))
          ;; Regime 1b: GPU-Native Hard Closed-Set `R1` Shortlist (`|O(C)| > 1`, `< 0.05 ms` LM-Head)!
          (let ((n-cl-direct (if (and s.grammar-hard-r1? s.grammar-raw-opt (fx>= s.r1-mask-buf-id 0))
                               (lr-structural-oracle-probe-strict-closed-set!
                                 s.grammar-raw-opt s.r1-closed-s32 64)
                               0)))
            (if (fx> n-cl-direct 0)
              (begin
                (pb-session-flush! s)
                (%pb-upload-r1-shortlist! s prog n-cl-direct)
                (let ((p-r1 (jacobi-device-driver-planner d)))
                  (sync-or-stash-mtp-b1-pre! p-r1 d (and (jacobi-lookahead-planner-sub-ms-slot-opt p-r1) #t) cur-tok))
                (let* ((seed s.step-seed)
                       (rc   (dynamic-wind
                               (lambda () (graph-tape-set-shortlist! tenc s.r1-mask-buf-id n-cl-direct))
                               (lambda () (gpu-prog-run-step! prog tenc cur-tok 0.0 seed s.meta4 #f))
                               (lambda () (graph-tape-clear-shortlist! tenc)))))
                  (set! s.step-seed (fx+ seed 1))
                  (if (or (not (fx= rc 0)) (fx> (u32vector-ref s.meta4 1) 0))
                    (values 0 1 'r1-shortlist-error)
                    (let ((nt (u32vector-ref s.meta4 0))
                          (w-us (flmax 1.0 (fl- (%now-us) t0))))
                      (s32vector-set! out-accepted 0 nt)
                      (when s.eagle-opt (eagle-engine-set-win-slot! s.eagle-opt 0))
                      (when s.dflash-opt (dflash-engine-commit-wave! s.dflash-opt 1 '#s32(0) nt))
                      (%pb-record-emitted! s cur-tok out-accepted 1)
                      (jacobi-device-observe-external-tokens! d cur-tok out-accepted 1 w-us)
                      (set! s.r1-closed-masked-steps (fx+ s.r1-closed-masked-steps 1))
                      (set! s.total-waves (fx+ s.total-waves 1))
                      (set! s.total-tokens (fx+ s.total-tokens 1))
                      (values 1 0 'r1-closed-shortlist)))))
              ;; Draft 16K Prefix-Trie Tree `V` (`turn-0?` direct path; confidence-tiered ramp).
              (let* ((planner (jacobi-device-driver-planner d))
                 (budget  (jacobi-lookahead-planner-lookahead-budget planner))
                 (slot    (jacobi-lookahead-planner-sub-ms-slot-opt planner))
                 (turn-0? (fx= s.turn-tokens-emitted 0))
                 (hot?    (fx> s.accept-streak 0))
                 (cold-cap (ect-moe-cold-probe-batch-cap has-m?)))
            ;; `PO-1` Read-After-Write fence: Wave 0 (`turn-0? = #t`) skips corpus reads
            ;; cleanly (zero TTFT wait!), while Wave >= 1 awaits any overlapped corpus seeding.
            (unless turn-0?
              (collapse-frontier-await-corpus-seed! s.frontier-cache))
            (s32vector-set! s.v-toks-buf 0 cur-tok)
            (s32vector-set! s.v-pars-buf 0 -1)
            ;; `PO-4`: Probe wait-free O(1) POO lazy frontier cache FIRST (~1.4 us)!
            ;; On a fresh suffix frontier hit, bypass serial `suffix-drafter-propose-from-root!`.
            (let* ((pf-branches (if turn-0?
                                  '()
                                  (let-values (((fh? fent) (collapse-frontier-try-ref
                                                             s.frontier-cache cur-tok
                                                             (collapse-frontier-ctx-hash s.prev2-tok s.prev1-tok cur-tok 0))))
                                    (if (and fh? (collapse-frontier-entry? fent))
                                      (let ((p0 (collapse-frontier-entry-primary-opt fent))
                                            (xs (collapse-frontier-entry-extra-list fent)))
                                        (if p0 (cons p0 xs) xs))
                                      '()))))
                   (pf-sx-hit (let lp-sx ((xs pf-branches))
                                (cond ((null? xs) #f)
                                      ((and (collapse-aux-branch? (car xs))
                                            (eq? (collapse-aux-branch-src (car xs)) 'suffix)
                                            (fx> (collapse-aux-branch-len (car xs)) 1))
                                       (car xs))
                                      (else (lp-sx (cdr xs)))))))
            (let-values (((sx-n sx-br sx-ml)
                          (cond
                            (turn-0? (values 1 0 0))
                            (pf-sx-hit
                             (let* ((br (:- pf-sx-hit collapse-aux-branch))
                                    (bn (fxmin wave-cap (collapse-aux-branch-len br)))
                                    (bt (collapse-aux-branch-toks br))
                                    (bp (collapse-aux-branch-pars br)))
                               (do ((i 0 (fx+ i 1))) ((fx>= i bn))
                                 (s32vector-set! s.v-toks-buf i (s32vector-ref bt i))
                                 (s32vector-set! s.v-pars-buf i (s32vector-ref bp i)))
                               (values bn (collapse-aux-branch-branches br) (collapse-aux-branch-match-len br))))
                            (else
                             (suffix-drafter-propose-from-root!
                               s.suffix-drv ring tlen cur-tok 0
                               s.v-toks-buf s.v-pars-buf 1 wave-cap 2 #t cold-cap hot?
                               s.turn-tokens-emitted)))))
              ;; ADR-0246 RB-8A/BT-8A: Entropy-gated cold-probe guard blocks negative-ROI
              ;; high-surprisal probes when calibrated E[L] does not beat live tau(B)!
              (let* ((sx-admit? (and (fx> sx-n 1)
                                     (entropy-governor-admit-cold-probe?
                                       s.entropy-gov sx-ml sx-n hot? #f)))
                     (sx-n-eff  (if sx-admit? sx-n 1))
                     (sx-br-eff (if sx-admit? sx-br 0)))
              (let-values (((fed-win fed-n fed-br tj-hit?)
                            (draft-federation-select-wave!
                              DraftFederationArbiter. s.suffix-drv ring tlen cur-tok
                              sx-n-eff sx-br-eff wave-cap cold-cap hot?
                              s.turn-tokens-emitted s.trace-jit-opt
                              s.v-toks-buf s.v-pars-buf room has-r? has-m?
                              sx-ml-eff: (if sx-admit? sx-ml 0))))
              ;; `CP-4`: Snapshot `fed-aux` BEFORE `epistemic-context` can overwrite `v-toks-buf`
              ;; so BOTH independent branches survive for multi-drafter disjoint grafting!
              (let ((fed-aux (if (and (or (eq? fed-win 'suffix) (eq? fed-win 'trace-jit)) (fx> fed-n 1))
                               (%pb-snapshot-aux-branch fed-win s.v-toks-buf s.v-pars-buf fed-n fed-br (if sx-admit? sx-ml 0) tj-hit?)
                               #f)))
              (let-values (((ec-n0 ec-br0 ec-ml0 _ec-src)
                            (cond
                              ((and (not turn-0?) (not (eq? fed-win 'suffix)) (not (eq? fed-win 'trace-jit)) s.epistemic-ctx-opt (fx> wave-cap 1))
                               (epistemic-context-bridge-propose-wave! s.epistemic-ctx-opt cur-tok s.v-toks-buf s.v-pars-buf wave-cap))
                              ((and (not turn-0?) (eq? fed-win 'suffix) (fx<= fed-n 3) (fx<= sx-ml 2) s.epistemic-ctx-opt (fx> wave-cap fed-n))
                               (epistemic-context-bridge-propose-if-longer! s.epistemic-ctx-opt cur-tok s.v-toks-buf s.v-pars-buf wave-cap fed-n))
                              (else (values 1 0 0 'none)))))
              (let* ((ec-admit? (and (fx> ec-n0 1)
                                     (entropy-governor-admit-cold-probe?
                                       s.entropy-gov ec-ml0 ec-n0 hot? #f)))
                     (ec-n  (if ec-admit? ec-n0 1))
                     (ec-br (if ec-admit? ec-br0 0))
                     (ec-aux (if (fx> ec-n 1)
                               (%pb-snapshot-aux-branch 'epistemic-ctx s.v-toks-buf s.v-pars-buf ec-n ec-br ec-ml0 #f)
                               #f))
                     (hard-esc? (jacobi-device-hard-escape-active? d))
                     ;; `CP-3`: Wait-free O(1) POO lazy governance snapshot (framed across token commits!).
                     (gov-snap (collapse-frontier-cache-governance-snap
                                 s.frontier-cache
                                 (lambda ()
                                   (let ((df-sp (current-epistemic-collapse-think-oopp-spec)))
                                     (make-collapse-governance-snap
                                       (:- (.@ df-sp dflash-suffix-override-min-len) :fixnum)
                                       (:- (.@ df-sp dflash-verify-cap) :fixnum)
                                       (if has-m? (:- (.@ df-sp dflash-allow-moe-branch) :boolean) #t)
                                       (if (and has-r? has-m?) 8 16) has-r? has-m?)))))
                     ;; Grounded Turn-0 Admissible + Pre-Draft Hard-Escape Gate
                     ;; (`hard_escape_preempts_draft_zero_waste_and_zero_poisoning`):
                     ;; NEVER run DFlash/MTP/Suffix proposal on a hard-escape wave (`v-clamped = 1`),
                     ;; eliminating wasted diffusion latency and `emp-p-ewma` poisoning!
                     (df-on?  (and (not hard-esc?)
                                   s.dflash-opt
                                   (dflash-block-engine-has-weights? s.dflash-opt)
                                   (dflash-block-engine-tap-valid? s.dflash-opt)
                                   (or (not turn-0?)
                                       (fx> (dflash-block-engine-ctx-len s.dflash-opt) 0))))
                     (dec-cfg  (collapse-frontier-cache-decoding-cfg
                                 s.frontier-cache
                                 (lambda ()
                                   (project-feature-graph-overrides
                                     (dec.canonical-std-decoding-specs)
                                     (current-epistemic-collapse-think-oopp-spec)))))
                     (df-smin (collapse-governance-snap-df-smin gov-snap))
                     (df-vcap (collapse-governance-snap-df-vcap gov-snap))
                     (df-br?  (collapse-governance-snap-df-br? gov-snap))
                     (df-hw   (collapse-governance-snap-df-hw gov-snap))
                     (df-cd?  (and df-on?
                                   (or (fx> (dflash-block-engine-cooldown-rem s.dflash-opt) 0)
                                       (speculative-roi-gate-in-cooldown? (dflash-block-engine-roi-gate s.dflash-opt)))))
                     (df-pf-hit? (and df-on? (not df-cd?) (dflash-engine-prefetch-hit? s.dflash-opt cur-tok)))
                     (df-cap0 (fxmin (fxmin df-vcap df-hw) room))
                     (df-em   (if df-on? (inexact->exact (round (fl* (flmax 0.0 (flmin 1.0 (dflash-block-engine-emp-p-ewma s.dflash-opt))) 1000.0))) 0))
                     (tj-pre? (shannon-bpat-cjk-trace-jit-preempts-dflash? (eq? fed-win 'trace-jit) fed-n df-on? df-cd? df-em))
                     (mtp-elig? (and (not hard-esc?) slot (SubMsDraftSlotIface? slot)))
                     ;; Pillar 8B (`Pillar8PlainChatOoppAuxCliffAndHorizonLaw.lean` Section 2):
                     ;; Universal M-tile cliff verify-cap + prefetch-preserving aux preemption across
                     ;; `ec` and `suffix`/`trace-jit`, preventing `B=16` (`98-102 ms`) cliff spikes
                     ;; and wasted ready DFlash GPU prefetch discards (`0-ULP` GPU verified).
                     (aux-tau8-m  (if df-on? (inexact->exact (round (fl* (dflash-engine-tau-for-width s.dflash-opt 8) 1000.0))) 2600))
                     (aux-tau16-m (if df-on? (inexact->exact (round (fl* (dflash-engine-tau-for-width s.dflash-opt 16) 1000.0))) 2600))
                     (ec-r-bps    (dec.deep-verbatim-effective-r-bps ec-n ec-ml0 df-cap0 4500 (fx> ec-n 1)))
                     (fed-ml      (if sx-admit? sx-ml 0))
                     (fed-r-bps   (if tj-pre? 9000
                                    (dec.deep-verbatim-effective-r-bps fed-n fed-ml df-cap0 4500 (and (eq? fed-win 'suffix) (fx> fed-n 1)))))
                     (ec-eff-n    (if (fx> ec-n 1)
                                    (dec.aux-verify-width-cliff-cap ec-n df-cap0 ec-r-bps aux-tau8-m aux-tau16-m)
                                    ec-n))
                     (fed-eff-n   (if (fx> fed-n 1)
                                    (dec.aux-verify-width-cliff-cap fed-n df-cap0 fed-r-bps aux-tau8-m aux-tau16-m)
                                    fed-n))
                     (ec-deep?    (dec.deep-verbatim-superwave-admissible? ec-eff-n ec-ml0 df-cap0 (fx> ec-eff-n 1)))
                     (fed-deep?   (dec.deep-verbatim-superwave-admissible? fed-eff-n fed-ml df-cap0 (and (eq? fed-win 'suffix) (fx> fed-eff-n 1))))
                     (sx-cand-ec?
                       (or ec-deep?
                           (and (dec.aux-preempt-dflash-admissible?
                                  ec-eff-n df-cap0 df-on? df-pf-hit? (not df-cd?)
                                  (and (fx> ec-eff-n 1)
                                       (or (and (not df-on?) (not mtp-elig?))
                                           (fx>= ec-eff-n df-smin))))
                                (dec.aux-preempt-context-match-admissible?
                                  ec-eff-n ec-ml0 df-smin 5 df-on? (not df-cd?) df-pf-hit? #f
                                  (and (fx> ec-eff-n 1)
                                       (or (and (not df-on?) (not mtp-elig?))
                                           (fx>= ec-eff-n df-smin)))))))
                     (sx-cand-fed?
                       (if (eq? fed-win 'trace-jit)
                         (dec.trace-jit-preempt-dflash-admissible?
                           #t df-on? (not df-cd?)
                           (and (fx> fed-eff-n 1)
                                (or (and (not df-on?) (not mtp-elig?))
                                    (fx>= fed-eff-n df-smin) tj-pre?)))
                         (or fed-deep?
                             (and (dec.aux-preempt-dflash-admissible?
                                    fed-eff-n df-cap0 df-on? df-pf-hit? (not df-cd?)
                                    (and (eq? fed-win 'suffix)
                                         (or (and (not df-on?) (not mtp-elig?))
                                             (fx>= fed-eff-n df-smin))))
                                  (dec.aux-preempt-context-match-admissible?
                                    fed-eff-n fed-ml df-smin 5 df-on? (not df-cd?) df-pf-hit? #f
                                    (and (eq? fed-win 'suffix)
                                         (or (and (not df-on?) (not mtp-elig?))
                                             (fx>= fed-eff-n df-smin))))))))
                     (mtp-was-cd? (jacobi-device-mtp-in-cooldown? d))
                     (mtp-draft-us 0.0)
                     (mtp-admitted? #f))
              ;; Demand-driven ROI admission (`UnifiedSpeculativeRoiGateSafety`):
              ;; each drafter's gate is queried ONLY in the branch where it is selected,
              ;; guaranteeing zero cooldown burn on unselected waves and full draft+verify accounting.
              (let-values (((v-n br-cnt g-nodes draft-src)
                            (cond (hard-esc? (values 1 0 0 'none))
                                  ((and sx-cand-ec? (or (not has-m?) (%pb-sx-roi-admit? s)))
                                   (values ec-eff-n (if (fx< ec-eff-n ec-n) 0 ec-br) 0 'other))
                                  ((and sx-cand-fed? (or (not has-m?) (%pb-sx-roi-admit? s)))
                                   (when fed-aux
                                     (do ((i 0 (fx+ i 1))) ((fx>= i fed-eff-n))
                                       (s32vector-set! s.v-toks-buf i (s32vector-ref (collapse-aux-branch-toks fed-aux) i))
                                       (s32vector-set! s.v-pars-buf i (s32vector-ref (collapse-aux-branch-pars fed-aux) i))))
                                   (values fed-eff-n (if (fx< fed-eff-n fed-n) 0 fed-br) 0 'other))
                                  ((and s.eagle-opt (eagle-tree-draft-engine-has-weights? s.eagle-opt) (eagle-tree-draft-engine-tap-valid? s.eagle-opt))
                                   (let-values (((en el _hb) (eagle-engine-propose-tree! s.eagle-opt cur-tok s.v-toks-buf s.v-pars-buf (fxmin (if has-m? 8 16) room))))
                                     (set! s.last-eagle-el el) (set! s.last-eagle-obs (eagle-tree-draft-engine-last-roll-ms s.eagle-opt)) (values en (if (fx> en 2) 1 0) 0 'other)))
                                  ((and df-on? (dflash-engine-roi-admit? s.dflash-opt))
                                   ;; `CP-4`: Multi-drafter disjoint grafting without shared-buffer clobbering!
                                   ;; Preserves ALL independent auxiliary branches (`ec`, `suffix`/`trace-jit`,
                                   ;; and POO-memoized `frontier-cache` branches) and grafts every disjoint
                                   ;; sibling into spare verification slots `< df-cap` (`0-ULP` GPU verified).
                                   (let* ((aux-ok?    (or (not has-m?) (%pb-sx-roi-admit? s)))
                                          (raw-df-cap (fxmin (fxmin df-vcap df-hw) room))
                                          ;; Pillar 6B: Shannon Hardware-Tile-Cliff Verify-Cap Law (`M_tile = 8` quantum):
                                          ;; keeps speculative tree forks & grafts strictly inside the 1-pass `M=8` tile
                                          ;; quantum (`~53 ms`) instead of crossing `B=8->9` (`~76.5 ms`, `+43.5%` tax),
                                          ;; while still admitting `raw-df-cap` when high-yield exact spans dominate the cliff!
                                          (tau8-m     (inexact->exact (round (fl* (dflash-engine-tau-for-width s.dflash-opt 8) 1000.0))))
                                          (tau16-m    (inexact->exact (round (fl* (dflash-engine-tau-for-width s.dflash-opt 16) 1000.0))))
                                          (base-el-m  (fxmax 1500 (inexact->exact (round (fl* (flmax 1.5 (dflash-block-engine-last-el s.dflash-opt)) 1000.0)))))
                                          (tail-gain  (dec.dflash-horizon-tail-gain-milli df-em))
                                          (cliff-cap  (if dec-cfg
                                                        (:- (apply-feature-law dec.DflashDecodingProto.
                                                                               'tile-cliff-verify-cap
                                                                               dec-cfg raw-df-cap base-el-m tail-gain tau8-m tau16-m)
                                                            :fixnum)
                                                        (dec.tile-cliff-verify-cap raw-df-cap base-el-m tail-gain tau8-m tau16-m)))
                                          (df-ir?     (or (not has-m?)
                                                          (let ((pd (and prog (pre-wired-expert-slab-driver-for-prog prog))))
                                                            (and (pre-wired-expert-slab-driver? pd)
                                                                 (pre-wired-expert-slab-driver-inram-strided? pd)))))
                                          (df-cap     (dflash-decoupled-verify-cap
                                                        df-ir?
                                                        (dflash-block-engine-block-size s.dflash-opt)
                                                        raw-df-cap cliff-cap))
                                          ;; `SG-5` + `SG-8d/e`: Zero-GPU soft-shadow KV-synthesized `:gerbil-parser` forced-skeleton
                                          ;; branch (`hard-r1? = #f`, verified `0-ULP` by target GPU!).
                                          (soft-gram-aux
                                            (if (and s.grammar-opt (not s.grammar-hard-r1?) (fx> df-cap 2))
                                              (let* ((lim (fxmin 15 (fx- df-cap 1)))
                                                     (gk  (fxmax 0 (fxmin lim
                                                                          (:- (if (lr-structural-oracle? s.grammar-raw-opt)
                                                                                (lr-structural-oracle-probe-soft-forced-span!
                                                                                  (:- s.grammar-raw-opt lr-structural-oracle)
                                                                                  s.r1-probe-buf lim)
                                                                                (StructuralGrammarOracleIface-probe-forced-span!
                                                                                  s.grammar-opt cur-tok s.r1-probe-buf lim))
                                                                              :fixnum)))))
                                                (if (fx> gk 0)
                                                  (let* ((bn  (fx+ gk 1))
                                                         (gtv (make-s32vector bn 0))
                                                         (gpv (make-s32vector bn -1)))
                                                    (s32vector-set! gtv 0 cur-tok)
                                                    (s32vector-set! gpv 0 -1)
                                                    (do ((i 0 (fx+ i 1))) ((fx>= i gk))
                                                      (s32vector-set! gtv (fx+ i 1) (s32vector-ref s.r1-probe-buf i))
                                                      (s32vector-set! gpv (fx+ i 1) i))
                                                    (make-collapse-aux-branch 'soft-grammar gtv gpv bn 0 8 #f))
                                                  #f))
                                              #f)))
                                     ;; `SG-3` + Pillar 5: Zero-GPU multi-scope streaming code-AST / symbol-tree
                                          ;; auxiliary branch governed directly by pure Tier-1 `Std.Decoding` laws!
                                          (let-values (((ast-tv ast-pv ast-n ast-ml ast-code? ast-sym? ast-dd)
                                                        (if s.streaming-ast-opt
                                                          (streaming-ast-drafter-propose-rich! s.streaming-ast-opt cur-tok df-cap)
                                                          (values #f #f 0 0 #f #f 0))))
                                            (let* ((ast-aux
                                                     (and (dec.ast-cross-drafter-graft-admissible?
                                                            ast-code? ast-n ast-ml df-cap has-m? ast-sym?)
                                                          (make-collapse-aux-branch 'streaming-ast ast-tv ast-pv ast-n 0 ast-ml #f)))
                                                   (aux-branches
                                                     (append (if soft-gram-aux (list soft-gram-aux) '())
                                                             (if ast-aux (list ast-aux) '())
                                                             (if aux-ok?
                                                               (append (if ec-aux (list ec-aux) '())
                                                                       (if fed-aux (list fed-aux) '())
                                                                       pf-branches)
                                                               '())))
                                                   (raw-gram-n (if soft-gram-aux (collapse-aux-branch-len soft-gram-aux) 0))
                                                   (eff-gram-n (if (and soft-gram-aux
                                                                        (soft-shadow-bypass-dflash-admissible?
                                                                          #t s.grammar-hard-r1? raw-gram-n 6))
                                                                 raw-gram-n
                                                                 (fxmin 5 raw-gram-n)))
                                                   (eff-ast-n  (if ast-aux (collapse-aux-branch-len ast-aux) 0))
                                                   (ast-min    (if dec-cfg
                                                                 (:- (apply-feature-law dec.StreamingAstDecodingProto.
                                                                                        'ast-symbol-preempt-min-len
                                                                                        dec-cfg ast-code? ast-sym? ast-dd df-smin)
                                                                     :fixnum)
                                                                 (dec.ast-symbol-preempt-min-len ast-code? ast-sym? ast-dd df-smin)))
                                                   (copy-aux!
                                                     (lambda (br n)
                                                       (do ((i 0 (fx+ i 1))) ((fx>= i n))
                                                         (s32vector-set! s.v-toks-buf i (s32vector-ref (collapse-aux-branch-toks br) i))
                                                         (s32vector-set! s.v-pars-buf i (s32vector-ref (collapse-aux-branch-pars br) i))))))
                                              ;; Pillar 5A: Pure Tier-1 `Std.Decoding` `multi-drafter-ast-wave-arbitrate`
                                              ;; replaces handwritten preemption & fallback branches (`0-ULP` GPU verified).
                                              (let-values (((pre-win pre-w)
                                                            (dec.multi-drafter-ast-wave-arbitrate
                                                              #f df-cap df-on? df-pf-hit? (not df-cd?) #t
                                                              eff-gram-n eff-ast-n ast-min df-cap)))
                                                (case pre-win
                                                  ((soft-grammar)
                                                   (copy-aux! soft-gram-aux pre-w)
                                                   (values pre-w 0 pre-w 'other))
                                                  ((streaming-ast)
                                                   (copy-aux! ast-aux pre-w)
                                                   (values pre-w 0 pre-w 'other))
                                                  (else
                                                   (let-values (((dn dbr del) (dflash-engine-propose-tree! s.dflash-opt cur-tok s.v-toks-buf s.v-pars-buf df-cap df-br? #f)))
                                                     (set! s.last-eagle-el del)
                                                     (set! s.last-eagle-obs (dflash-block-engine-last-obs-ms s.dflash-opt))
                                                     (if (fx<= dn 1)
                                                       (let-values (((fb-win fb-w)
                                                                     (dec.multi-drafter-ast-wave-arbitrate
                                                                       #f df-cap df-on? df-pf-hit? (not df-cd?) #f
                                                                       raw-gram-n eff-ast-n ast-min 1)))
                                                         (case fb-win
                                                           ((soft-grammar)
                                                            (copy-aux! soft-gram-aux fb-w)
                                                            (values fb-w 0 fb-w 'other))
                                                           ((streaming-ast)
                                                            (copy-aux! ast-aux fb-w)
                                                            (values fb-w 0 fb-w 'other))
                                                           (else
                                                            (cond
                                                              ((and (fx> ec-n 1) aux-ok?)
                                                               (when ec-aux (copy-aux! ec-aux ec-n))
                                                               (values ec-n ec-br 0 'other))
                                                              ((and (or (eq? fed-win 'suffix) (eq? fed-win 'trace-jit)) aux-ok?)
                                                               (when fed-aux (copy-aux! fed-aux fed-n))
                                                               (values fed-n fed-br 0 'other))
                                                              ;; Pillar 7C: Zero-GPU Streaming-AST rescue on DFlash `eblk`
                                                              ;; (`Pillar7Bk128DualWeightTilePhysicsAndAstRescueLaw.lean` Section 3).
                                                              ((and (s32vector? ast-tv) (s32vector? ast-pv)
                                                                    (dec.ast-dflash-unavailable-rescue-admissible?
                                                                      #f ast-code? ast-sym? ast-n df-cap))
                                                               (let ((rw (dec.ast-rescue-effective-width
                                                                           #f ast-code? ast-sym? ast-n df-cap)))
                                                                 (do ((i 0 (fx+ i 1))) ((fx>= i rw))
                                                                   (s32vector-set! s.v-toks-buf i (s32vector-ref (:- ast-tv :s32vector) i))
                                                                   (s32vector-set! s.v-pars-buf i (s32vector-ref (:- ast-pv :s32vector) i)))
                                                                 (values rw 0 rw 'other)))
                                                              (else (values 1 0 0 'none))))))
                                                       ;; Pillar 5B + 6B: Cross-Drafter Structured Streaming-AST / Symbol-Tree
                                                       ;; Spine-Tip Extension governed by `ast-cross-drafter-extension-budget`
                                                       ;; and `tile-cliff-verify-cap` (only crosses `M=8` cliff if exact gain dominates!).
                                                       (let-values (((en0 _ext-add)
                                                                     (let* ((ext-code? (and s.streaming-ast-opt
                                                                                            (streaming-ast-drafter-in-code? s.streaming-ast-opt)))
                                                                            (ext-dd    (if s.streaming-ast-opt
                                                                                         (streaming-ast-drafter-delim-depth s.streaming-ast-opt)
                                                                                         0))
                                                                            (ext-bud   (if dec-cfg
                                                                                         (:- (apply-feature-law dec.StreamingAstDecodingProto.
                                                                                                                'ast-cross-drafter-extension-budget
                                                                                                                dec-cfg dn raw-df-cap ext-code? ast-sym? ext-dd)
                                                                                             :fixnum)
                                                                                         (dec.ast-cross-drafter-extension-budget
                                                                                           dn raw-df-cap ext-code? ast-sym? ext-dd))))
                                                                       (if (and s.streaming-ast-opt (fx>= dn 4) (fx>= ext-bud 2))
                                                                         (let-values (((tip-i tip-prev tip-tok)
                                                                                       (dflash-find-primary-spine-tip s.v-toks-buf s.v-pars-buf dn)))
                                                                           (if (fx>= tip-i 1)
                                                                             (let-values (((etv elen eml inc?)
                                                                                           (streaming-ast-drafter-propose-from-pair!
                                                                                             s.streaming-ast-opt tip-prev tip-tok ext-bud)))
                                                                               (if (and (s32vector? etv) (fx>= elen 2))
                                                                                 (let* ((ext-cap (if dec-cfg
                                                                                                   (:- (apply-feature-law dec.DflashDecodingProto.
                                                                                                                          'tile-cliff-verify-cap
                                                                                                                          dec-cfg raw-df-cap base-el-m (fx* elen 900) tau8-m tau16-m)
                                                                                                       :fixnum)
                                                                                                   (dec.tile-cliff-verify-cap raw-df-cap base-el-m (fx* elen 900) tau8-m tau16-m)))
                                                                                        (cand-n  (dec.spine-tip-extended-nodes dn elen ext-cap))
                                                                                        (tb-m    (inexact->exact (round (fl* (dflash-engine-tau-for-width s.dflash-opt dn) 1000.0))))
                                                                                        (te-m    (inexact->exact (round (fl* (dflash-engine-tau-for-width s.dflash-opt cand-n) 1000.0)))))
                                                                                   (if (fx> cand-n dn)
                                                                                     (dflash-extend-spine-with-aux!
                                                                                       s.v-toks-buf s.v-pars-buf dn tip-i etv elen eml ext-cap tb-m te-m inc?)
                                                                                     (values dn 0)))
                                                                                 (values dn 0)))
                                                                             (values dn 0)))
                                                                         (values dn 0)))))
                                                         (if (and (pair? aux-branches) (fx< en0 df-cap))
                                                           (let-values (((hn hbr _gn)
                                                                         (collapse-frontier-graft-multi-aux!
                                                                           s.frontier-cache s.v-toks-buf s.v-pars-buf
                                                                           en0 dbr aux-branches df-cap)))
                                                             (values hn hbr 0 'dflash))
                                                           (values en0 dbr 0 'dflash))))))))))))
                                  ((and mtp-elig? (jacobi-device-mtp-roi-admit? d #t))
                                   ;; (`MultiSourceWavefrontCollapseLaw.lean` `C1`..`C3`):
                                   ;; Unify Neural MTP with Zero-GPU `StreamingAstDrafter`, `Episode-Cache`,
                                   ;; `Suffix/Trace-JIT`, and `Frontier-Cache` inside ONE `B <= 8` `Split-Ind` 1-CB wave!
                                   (let* ((pdrv-m     (and prog (pre-wired-expert-slab-driver-for-prog prog)))
                                          (over-m?    (and (pre-wired-expert-slab-driver? pdrv-m)
                                                           (not (pre-wired-expert-slab-driver-inram-strided? pdrv-m))))
                                          (spl-m?     (and (pre-wired-expert-slab-driver? pdrv-m)
                                                           (pre-wired-expert-slab-driver-split-ind-batch-ready? pdrv-m)))
                                          (hw-zb-cap  (if has-r? +jacobi-gdn-zero-blit-cap+ +jacobi-pure-attn-tree-cap+))
                                          (verify-cap (.call RateDistortionContractMixin. wavefront-verify-width-cap
                                                             has-r? spl-m? (not over-m?) room hw-zb-cap))
                                          ;; `SG-5`/`SG-8` -> `MTP` unification: zero-GPU deterministic soft-shadow
                                          ;; grammar forced span (`bn >= 4`, linear chain `<= 8`) bypasses `blk.40` completely!
                                          (soft-gk (if (and s.grammar-opt (not s.grammar-hard-r1?) (fx> verify-cap 3))
                                                     (let ((glim (fxmin 7 (fx- verify-cap 1))))
                                                       (fxmax 0 (fxmin glim
                                                                       (:- (if (lr-structural-oracle? s.grammar-raw-opt)
                                                                             (lr-structural-oracle-probe-soft-forced-span!
                                                                               (:- s.grammar-raw-opt lr-structural-oracle)
                                                                               s.r1-probe-buf glim)
                                                                             (StructuralGrammarOracleIface-probe-forced-span!
                                                                               s.grammar-opt cur-tok s.r1-probe-buf glim))
                                                                           :fixnum))))
                                                     0))
                                          (ast-aux (if (and s.streaming-ast-opt (fx> verify-cap 2))
                                                     (let-values (((atv apv an aml)
                                                                   (streaming-ast-drafter-propose! s.streaming-ast-opt cur-tok verify-cap)))
                                                       (and (fx> an 1)
                                                            (fx>= aml 3)
                                                            (make-collapse-aux-branch 'streaming-ast atv apv an 0 aml #f)))
                                                     #f))
                                          (mtp-aux-branches
                                            (append (if ast-aux (list ast-aux) '())
                                                    (if ec-aux (list ec-aux) '())
                                                    (if fed-aux (list fed-aux) '())
                                                    pf-branches)))
                                     (cond
                                       ((fx>= soft-gk 3)
                                        (let ((gn (fx+ soft-gk 1)))
                                          (s32vector-set! s.v-toks-buf 0 cur-tok)
                                          (s32vector-set! s.v-pars-buf 0 -1)
                                          (do ((i 0 (fx+ i 1))) ((fx>= i soft-gk))
                                            (s32vector-set! s.v-toks-buf (fx+ i 1) (s32vector-ref s.r1-probe-buf i))
                                            (s32vector-set! s.v-pars-buf (fx+ i 1) i))
                                          (values gn 0 gn 'other)))
                                       ;; Zero-GPU high-confidence Streaming-AST preemption (`>= 5` tokens, 0 `blk.40` draft cost!)
                                       ((and ast-aux (fx>= (collapse-aux-branch-len ast-aux) 5))
                                        (let ((an (fxmin verify-cap (collapse-aux-branch-len ast-aux))))
                                          (do ((i 0 (fx+ i 1))) ((fx>= i an))
                                            (s32vector-set! s.v-toks-buf i (s32vector-ref (collapse-aux-branch-toks ast-aux) i))
                                            (s32vector-set! s.v-pars-buf i (s32vector-ref (collapse-aux-branch-pars ast-aux) i)))
                                          (values an 0 an 'other)))
                                       (else
                                        (let* ((tm-d0    (%now-us))
                                               (draft-hw (if (and has-m? has-r? over-m? spl-m?) (fxmin 4 verify-cap) (mtp-overram-verify-cap has-m? has-r? over-m? verify-cap)))
                                               (h-live   (if (pre-wired-expert-slab-driver? pdrv-m) (pre-wired-expert-slab-driver-live-entropy-mbits pdrv-m) -1))
                                               (raw-fl-m (if (pre-wired-expert-slab-driver? pdrv-m) (pre-wired-expert-slab-driver-res-mass-floor-q16 pdrv-m) 39322))
                                               (cfg-roll (fxmax 2 (active-headroom-mtp-rollout-cap)))
                                               (eff-roll (overram-split-ind-effective-rollout-cap has-m? has-r? over-m? spl-m? cfg-roll))
                                               (raw-roll (cond ((not (and has-m? over-m?)) (fxmax 3 cfg-roll))
                                                               ((and spl-m? (fx< h-live 0)) (fxmin eff-roll 2))
                                                               (else (:- (.call RateDistortionContractMixin. mtp-rollout-cap raw-fl-m (fx>= h-live 0) h-live eff-roll) :fixnum))))
                                               (ent-roll (overram-split-ind-mtp-active-rollout-floor has-m? has-r? over-m? spl-m? eff-roll raw-roll))
                                               (mcap     (jacobi-device-mtp-adaptive-width d draft-hw ent-roll spl-m?))
                                               (want-n   (fxmax 0 (fxmin 4 (fx- mcap 1))))
                                               (s-tmp    (if (fx> want-n 0) (make-s32vector want-n 0) '#s32()))
                                               (sn       (if (fx> want-n 0) (fxmax 0 (fxmin want-n (:- (SubMsDraftSlotIface-propose-lookahead! slot cur-tok s-tmp want-n) :fixnum))) 0)))
                                          (set! mtp-draft-us (flmax 0.0 (fl- (%now-us) tm-d0)))
                                          (if (not (eq? (mtp-effective-draft-source sn (fx+ 1 sn)) 'mtp))
                                            (values 1 0 0 'none)
                                            (let ((vn (fx+ 1 sn)))
                                              (set! mtp-admitted? #t)
                                              (s32vector-set! s.v-toks-buf 0 cur-tok) (s32vector-set! s.v-pars-buf 0 -1)
                                              (do ((i 0 (fx+ i 1))) ((fx>= i sn))
                                                (s32vector-set! s.v-toks-buf (fx+ i 1) (s32vector-ref s-tmp i))
                                                (s32vector-set! s.v-pars-buf (fx+ i 1) i))
                                              ;; Zero-GPU Streaming-AST Spine-Tip Tail-Extension & Pure-Linear Aux Extension
                                              (let* ((en0
                                                       (if (and s.streaming-ast-opt (fx>= vn 2) (fx< vn verify-cap))
                                                         (let-values (((tip-i tip-prev tip-tok) (dflash-find-primary-spine-tip s.v-toks-buf s.v-pars-buf vn)))
                                                           (if (fx>= tip-i 1)
                                                             (let-values (((etv elen _eml _inc?) (streaming-ast-drafter-propose-from-pair! s.streaming-ast-opt tip-prev tip-tok (fx- verify-cap vn))))
                                                               (let ((add-n (if (s32vector? etv) (.call RateDistortionContractMixin. wavefront-spine-tail-extend-count vn elen verify-cap) 0)))
                                                                 (when (fx> add-n 0)
                                                                   (let lp-ext ((i 0) (par tip-i))
                                                                     (when (fx< i add-n)
                                                                       (let ((dst (fx+ vn i)))
                                                                         (s32vector-set! s.v-toks-buf dst (s32vector-ref etv i))
                                                                         (s32vector-set! s.v-pars-buf dst par)
                                                                         (lp-ext (fx+ i 1) dst)))))
                                                                 (fx+ vn add-n)))
                                                             vn))
                                                         vn))
                                                     (en1 (if (and (fx>= en0 2) (fx< en0 verify-cap) (pair? mtp-aux-branches))
                                                            (collapse-extend-linear-spine-from-aux! s.frontier-cache s.v-toks-buf s.v-pars-buf en0 mtp-aux-branches (fxmin 6 verify-cap) (if (and over-m? has-m?) 4 0))
                                                            en0))
                                                     (en2 (if (and (fx>= en1 2) (fx< en1 (fxmin 6 verify-cap)))
                                                            (suffix-drafter-extend-linear-tip! s.suffix-drv ring tlen s.v-toks-buf s.v-pars-buf en1 6 verify-cap 3)
                                                            en1)))
                                                (if (and (overram-linear-mtp-aux-graft-admissible? over-m? has-r? has-m?)
                                                         (pair? mtp-aux-branches)
                                                         (fx> (.call RateDistortionContractMixin. wavefront-aux-graft-budget en2 verify-cap) 0))
                                                  (let-values (((hn hbr _gn) (collapse-frontier-graft-multi-aux! s.frontier-cache s.v-toks-buf s.v-pars-buf en2 0 mtp-aux-branches verify-cap)))
                                                    (values hn hbr 0 'mtp))
                                                  (values en2 0 0 'mtp))))))))))
                                  (turn-0? (values 1 0 0 'none))
                                  ((and s.grammar-opt (not s.grammar-hard-r1?))
                                   (let-values (((vn br gn) (jacobi-build-multibranch-tree-v! s.mb-pool s.prev2-tok s.prev1-tok cur-tok s.v-toks-buf s.v-pars-buf (fxmin (if has-r? 8 16) room) has-r? s.grammar-opt #f budget)))
                                     (values vn br gn 'other)))
                                  ((and (not has-m?) (entropy-governor-admit-cold-probe? s.entropy-gov 3 2 hot? #f))
                                   (let-values (((vn br gn) (jacobi-build-multibranch-tree-v! s.mb-pool s.prev2-tok s.prev1-tok cur-tok s.v-toks-buf s.v-pars-buf (fxmin (if has-r? 4 6) room) has-r? #f #f 0)))
                                     (values vn br gn 'other)))
                                  ;; Zero-GPU Streaming-AST rescue when DFlash/MTP is in cooldown / unavailable,
                                  ;; strictly gated by `s.sx-roi-gate` on MoE so unprofitable Over-RAM waves
                                  ;; never bypass cooldown (`CoupledRateDistortionPhaseTransitionLaw.lean`).
                                  ((and s.streaming-ast-opt (fx>= room 2)
                                        (or (not has-m?) (not (speculative-roi-gate-in-cooldown? s.sx-roi-gate))))
                                   (let ((rcap (fxmin (if (and has-m? over-m?) 4 8) room)))
                                     (let-values (((ast-tv ast-pv ast-n _ast-ml ast-code? ast-sym? _ast-dd)
                                                   (streaming-ast-drafter-propose-rich! s.streaming-ast-opt cur-tok rcap)))
                                       (if (and (s32vector? ast-tv) (s32vector? ast-pv)
                                                (dec.ast-dflash-unavailable-rescue-admissible?
                                                  #f ast-code? ast-sym? ast-n rcap)
                                                (or (not has-m?) (%pb-sx-roi-admit? s)))
                                         (let ((rw (dec.ast-rescue-effective-width
                                                     #f ast-code? ast-sym? ast-n rcap)))
                                           (do ((i 0 (fx+ i 1))) ((fx>= i rw))
                                             (s32vector-set! s.v-toks-buf i (s32vector-ref (:- ast-tv :s32vector) i))
                                             (s32vector-set! s.v-pars-buf i (s32vector-ref (:- ast-pv :s32vector) i)))
                                           (values rw 0 rw 'other))
                                         (values 1 0 0 'none)))))
                                  (else (values 1 0 0 'none)))))
                (set! s.grammar-tree-nodes (fx+ s.grammar-tree-nodes g-nodes))
                (let* ((c-int      (jacobi-lookahead-planner-canary-interval planner))
                       (c-cnt      (jacobi-lookahead-planner-waves-since-shrink planner))
                       (canary-due? (and (not has-m?) (fx> (jacobi-lookahead-planner-max-lookahead-slots planner) 0)
                                         (fx= budget 0) (fx>= (fx+ c-cnt 1) c-int)))
                       (pure-b1?   (dflash-moe-pure-b1-admissible?
                                     v-n (jacobi-device-escape-active? d) budget
                                     (and slot #t) mtp-admitted? has-m? df-on? canary-due?)))
                  (cond
                    ;; Regime 3a: Campaign 2B `MoECertifiedSparseDriver.` on MoE pure prose!
                    ((and pure-b1? s.moe-sparse-opt
                          (moe-certified-sparse-driver-supported? s.moe-sparse-opt))
                     (when (and s.cegar-opt (cegar-exit-has-pending-tail? s.cegar-opt))
                       (pb-session-flush! s))
                     (sync-or-stash-mtp-b1-pre! planner d (and slot #t) cur-tok mtp-was-cd?)
                     (let* ((seed s.step-seed)
                            (rc   (moe-sparse-exec-step! s.moe-sparse-opt cur-tok 0.0 seed s.meta4)))
                       (set! s.step-seed (fx+ seed 1))
                       (if (or (not (fx= rc 0)) (fx> (u32vector-ref s.meta4 1) 0))
                         (values 0 1 'moe-sparse-error)
                         (begin
                           (%pb-finish-b1-step! s cur-tok out-accepted
                                                (jacobi-device-apply-b1-post-guard! d (u32vector-ref s.meta4 0)) t0)
                           (set! s.moe-sparse-b1-steps (fx+ s.moe-sparse-b1-steps 1))
                           (values 1 0 'moe-sparse-b1)))))
                    ;; Regime 3b: Campaign 2A `cegar-exit-session` on dense pure prose!
                    ((and pure-b1? s.cegar-opt (cegar-exit-session-supported? s.cegar-opt))
                     (let-values (((nt nanf _ex? _mrg) (cegar-exit-exec-step! s.cegar-opt cur-tok #t #t)))
                       (if (or (fx< nt 0) (fx> nanf 0))
                         (values 0 1 'cegar-error)
                         (begin
                           (%pb-finish-b1-step! s cur-tok out-accepted
                                                (jacobi-device-apply-b1-post-guard! d nt) t0)
                           (set! s.cegar-b1-steps (fx+ s.cegar-b1-steps 1))
                           (values 1 0 'cegar-b1)))))
                    ;; Regime 3c: Direct zero-overhead `B=1` execution with unified warm-probe pruner ROI gate
                    ;; (`pruner_roi_gate_rejects_slower_pruner_on_pure_b1`) and Above-Shannon certificate-gated
                    ;; `FR-Spec` Shortlist LM-Head (`Q6kTwoHalfZeroSpillAndAdaptiveDflashHorizonSafety.lean`).
                    (pure-b1?
                     (pb-session-flush! s)
                     (sync-or-stash-mtp-b1-pre! planner d (and slot #t) cur-tok mtp-was-cd?)
                     ;; `SQ-4`: Drain any in-flight DFlash FIFO CB before `t-b1-0` so `t1-ms-ewma`
                     ;; measures pure isolated `B=1` GPU latency without stale prefetch pollution.
                     (when s.dflash-opt
                       (dflash-engine-drain-inflight-fifo! s.dflash-opt))
                     (let* ((seed   s.step-seed)
                            (tm0    (graph-tape-encoder-cache-misses tenc))
                            (pdrv-s (pre-wired-expert-slab-driver-for-prog prog))
                            (ir-s?  (and (pre-wired-expert-slab-driver? pdrv-s)
                                         (pre-wired-expert-slab-driver-inram-strided? pdrv-s)
                                         #t))
                            (ho0-b1 (if (pre-wired-expert-slab-driver? pdrv-s)
                                      (pre-wired-expert-slab-driver-handoff-ops pdrv-s)
                                      0))
                            (crk    (if (pre-wired-expert-slab-driver? pdrv-s)
                                      (case (pre-wired-expert-slab-driver-cert-kind pdrv-s)
                                        ((bounded-kl) 0) ((argmax-invariant) 1) (else 2))
                                      2))
                            (sl-cap? #f)
                            (df-sl? (and s.dflash-opt
                                         (fx< (graph-tape-encoder-shortlist-buf-id tenc) 0)
                                         (let* ((df  (:- s.dflash-opt dflash-block-engine))
                                                (bid (dflash-block-engine-frspec-ids-bid df))
                                                (kfr (dflash-block-engine-K-fr df))
                                                (vsz (eagle-hidden-taps-vocab-size (dflash-block-engine-taps df))))
                                           (dec.target-lmhead-batch-shortlist-admissible? 1 crk hard-esc? #f (fx>= bid 0) #f kfr vsz))))
                            (b1-prn (if df-sl? #f (jacobi-device-pruner-for-b1 d tenc)))
                            (_b1p   (when (procedure? s.b1-prepare-fn)
                                      (s.b1-prepare-fn (gpu-prog-pos prog))))
                            (t-b1-0 (%now-us))
                            (rc     (if df-sl?
                                      (let ((df (:- s.dflash-opt dflash-block-engine)))
                                        (dynamic-wind
                                          (lambda () (graph-tape-set-shortlist! tenc (dflash-block-engine-frspec-ids-bid df) (dflash-block-engine-K-fr df)))
                                          (lambda () (gpu-prog-run-step! prog tenc cur-tok 0.0 seed s.meta4 #f s.b1-tok1-buf s.b1-out1-buf s.b1-st4-buf))
                                          (lambda () (graph-tape-clear-shortlist! tenc))))
                                      (gpu-prog-run-step! prog tenc cur-tok 0.0 seed s.meta4 b1-prn s.b1-tok1-buf s.b1-out1-buf s.b1-st4-buf)))
                            (t-b1-1 (%now-us)))
                       (set! s.step-seed (fx+ seed 1))
                       (if (or (not (fx= rc 0)) (fx> (u32vector-ref s.meta4 1) 0))
                         (values 0 1 'direct-b1-error)
                         (let* ((ho-io? (and (pre-wired-expert-slab-driver? pdrv-s)
                                             (fx> (pre-wired-expert-slab-driver-handoff-ops pdrv-s) ho0-b1)))
                                (cold?  (or ho-io? hard-esc? (fx> (graph-tape-encoder-cache-misses tenc) tm0)))
                                (w-us   (b1-isolated-wave-us t-b1-0 t-b1-1))
                                (cal-m  (dflash-b1-t1-calibration-mode
                                          cold? sl-cap? df-sl? s.sl-t1-calibrated?
                                          (entropy-tree-governor-t1-obs-count s.entropy-gov))))
                           (when (and df-sl? (not (eq? cal-m 'skip)))
                             (set! s.sl-t1-calibrated? #t))
                           (unless df-sl?
                             (jacobi-device-observe-b1-pruner-us! d (and b1-prn #t) w-us cold?))
                           ;; Zero-Lag Pre-Commit Silicon Entropy Sync (`PreCommitEntropySyncCalmEwmaAndRobustT1Law.lean`):
                           ;; strictly AFTER `[t-b1-0 .. t-b1-1]` (uncontaminated `t1`) and strictly BEFORE
                           ;; `%pb-finish-b1-step!` -> `dflash-engine-commit-wave!` so calm `B=1` recovery
                           ;; launches overlapped prefetch on the exact same wave.
                           (when (dec.precommit-entropy-sync-dispatch (procedure? s.entropy-sync-fn) #t)
                             (s.entropy-sync-fn 1))
                           (%pb-finish-b1-step! s cur-tok out-accepted
                                                (jacobi-device-apply-b1-post-guard! d (u32vector-ref s.meta4 0)) t0 cold? w-us cal-m)
                           (maybe-wake-overram-midturn-canary! prog s d slot)
                           (values 1 0 'direct-b1)))))
                    ;; Regime 2: Coalesced Multi-Branch Tree `V ∪ J` + Gap `G4` MoE Confinement!
                    (else
                     (pb-session-flush! s)
                     (let* ((pdrv-c  (and prog (pre-wired-expert-slab-driver-for-prog prog)))
                            (spl-c?  (and (pre-wired-expert-slab-driver? pdrv-c)
                                          (pre-wired-expert-slab-driver-split-ind-batch-ready? pdrv-c)))
                            (eff-cap (let ((raw-cap
                                             (cond
                                               (tj-hit? (trace-jit-bridge-effective-wave-cap s.trace-jit-opt has-r? has-m? hot? room))
                                               ((eq? draft-src 'dflash) (dflash-aligned-verify-cap wave-cap v-n df-hw room))
                                               ((and has-m? (not hot?) (not spl-c?) (eq? draft-src 'other)) (fxmin 4 wave-cap))
                                               (else wave-cap))))
                                       (if (and has-m? over-m?) (fxmin wave-cap raw-cap) raw-cap)))
                            (eff-vn  (fxmin v-n eff-cap))
                            (pos0-v  (if prog (gpu-prog-pos prog) 0))
                            (_b1p    (when (not (eq? draft-src 'mtp))
                                       (sync-or-stash-mtp-b1-pre! planner d (and slot #t) cur-tok mtp-was-cd?)))
                            (pdrv-r  (and prog (pre-wired-expert-slab-driver-for-prog prog)))
                            (b1cb0   (if (pre-wired-expert-slab-driver? pdrv-r)
                                       (pre-wired-expert-slab-driver-split-ind-batch-1cb-hits pdrv-r)
                                       0))
                            (bsbc0   (if (pre-wired-expert-slab-driver? pdrv-r)
                                       (pre-wired-expert-slab-driver-split-ind-batch-sb-compiles pdrv-r)
                                       0))
                            (ho0-sp  (if (pre-wired-expert-slab-driver? pdrv-r)
                                       (pre-wired-expert-slab-driver-handoff-ops pdrv-r)
                                       0))
                            (sbm0-sp (if (pre-wired-expert-slab-driver? pdrv-r)
                                       (pre-wired-expert-slab-driver-split-ind-sb-misses pdrv-r)
                                       0))
                            (crk     (if (pre-wired-expert-slab-driver? pdrv-r)
                                       (case (pre-wired-expert-slab-driver-cert-kind pdrv-r)
                                         ((bounded-kl) 0) ((argmax-invariant) 1) (else 2))
                                       2))
                            (df-sl?  (and s.dflash-opt
                                          (fx< (graph-tape-encoder-shortlist-buf-id tenc) 0)
                                          (let* ((df  (:- s.dflash-opt dflash-block-engine))
                                                 (bid (dflash-block-engine-frspec-ids-bid df))
                                                 (kfr (dflash-block-engine-K-fr df))
                                                 (vsz (eagle-hidden-taps-vocab-size (dflash-block-engine-taps df))))
                                            (dec.target-lmhead-batch-shortlist-admissible? eff-vn crk hard-esc? #f (fx>= bid 0) #f kfr vsz))))
                            (tm0     (graph-tape-encoder-cache-misses tenc))
                            (_pmth   (when (and (procedure? s.pre-multi-token-hook-opt)
                                                (.call RateDistortionContractMixin. open-span-recur-snapshot-required?
                                                       has-r? eff-vn))
                                       (s.pre-multi-token-hook-opt)))
                            (sc3-ucap (let ((cur-u (current-split-ind-sc3-ucap)))
                                        (cond
                                          ((fx> cur-u 0) cur-u)
                                          ((and has-m? over-m? (fx> eff-vn 1) (pre-wired-expert-slab-driver? pdrv-r))
                                           (let* ((pl (pre-wired-expert-slab-driver-pool pdrv-r))
                                                  (k0 (if (pre-wired-pool-state? pl) (pre-wired-pool-state-top-k pl) 8))
                                                  (e0 (if (pre-wired-pool-state? pl) (pre-wired-pool-state-n-experts pl) 256))
                                                  (hl (fxmax 0 (pre-wired-expert-slab-driver-live-entropy-mbits pdrv-r))))
                                             (sc3-speculative-union-cap #t eff-vn k0 e0 hl)))
                                          (else 0))))
                            (t-ver0  (%now-us)))
                     (let-values (((n-acc nanf jn _drops)
                                   (parameterize ((current-split-ind-sc3-ucap sc3-ucap))
                                     (if df-sl?
                                       (let* ((df (:- s.dflash-opt dflash-block-engine))
                                              (tp (dflash-block-engine-taps df))
                                              (q4-bid (dflash-block-engine-fr-q4gpu-bid df))
                                              (k-drf  (dflash-block-engine-K-fr-draft df))
                                              (use-q4-sl? (and (fx= (eagle-hidden-taps-lm-dtype tp) 2)
                                                               (fx>= q4-bid 0)
                                                               (fx>= k-drf 65536)
                                                               (fx>= eff-vn 2)
                                                               (fx<= eff-vn 16))))
                                         (dynamic-wind
                                           (lambda ()
                                             (if use-q4-sl?
                                               (graph-tape-set-shortlist! tenc (dflash-block-engine-frspec-ids-bid df) k-drf q4-bid k-drf)
                                               (graph-tape-set-shortlist! tenc (dflash-block-engine-frspec-ids-bid df) (dflash-block-engine-K-fr df))))
                                           (lambda ()
                                             (jacobi-device-exec-wave!
                                               d s.v-toks-buf s.v-pars-buf v-n out-accepted 0 eff-cap 0
                                               on-gpu-inflight-fn:
                                               (and (fx> eff-vn 1)
                                                    (lambda () (%pb-launch-gpu-inflight-frontier! s eff-vn wave-cap)))))
                                           (lambda () (graph-tape-clear-shortlist! tenc))))
                                       (jacobi-device-exec-wave!
                                         d s.v-toks-buf s.v-pars-buf v-n out-accepted 0 eff-cap 0
                                         on-gpu-inflight-fn:
                                         (and (fx> eff-vn 1)
                                              (lambda () (%pb-launch-gpu-inflight-frontier! s eff-vn wave-cap))))))))
                       (collapse-frontier-await-prefetch! s.frontier-cache)
                       (if (or (fx<= n-acc 0) (fx> nanf 0))
                         (values 0 1 'wave-error)
                         (begin
                           ;; Pure isolated target verification timing (`dflash_pure_verify_tau_and_coordinator_mirror_sound`):
                           ;; sampled strictly `[t-ver0 .. t-ver1]` around `jacobi-device-exec-wave!` so `tau(B)`
                           ;; is provably invariant to DFlash draft, stash-flush, and post-wave grounding latency!
                           (let* ((t-ver1     (%now-us))
                                  (t-ver-us   (flmax 1.0 (fl- t-ver1 t-ver0)))
                                  (w-ms       (dflash-pure-verify-wave-ms t-ver0 t-ver1))
                                  (flush-ms   (if s.dflash-opt (dflash-block-engine-last-flush-ms s.dflash-opt) 0.0))
                                  (cold-tape? (fx> (graph-tape-encoder-cache-misses tenc) tm0))
                                  (b1cb-hit?  (and (pre-wired-expert-slab-driver? pdrv-r)
                                                   (fx> (pre-wired-expert-slab-driver-split-ind-batch-1cb-hits pdrv-r) b1cb0)))
                                  (bsb-comp?  (and (pre-wired-expert-slab-driver? pdrv-r)
                                                   (fx> (pre-wired-expert-slab-driver-split-ind-batch-sb-compiles pdrv-r) bsbc0)))
                                  (ho-io?     (and (pre-wired-expert-slab-driver? pdrv-r)
                                                   (fx> (pre-wired-expert-slab-driver-handoff-ops pdrv-r) ho0-sp)))
                                  ;; On Over-RAM MoE+GDN (`has-m? && has-r?`), exempt genuine one-time
                                  ;; `B >= 2` Split-Ind 1-CB / Mode-B compiles (`Law OMR-1`) AND one-time
                                  ;; synchronous `prefill-handoff` SSD I/O (`SMH-3c`); recurring multi-chunk
                                  ;; fallbacks (`ho-io? = #f ∧ b1cb-hit? = #f ∧ bsb-comp? = #f`) stay charged!
                                  (roi-cold?  (overram-wave-roi-cold? cold-tape? has-m? has-r? (or b1cb-hit? bsb-comp?) ho-io?)))
                              (when (not (eq? draft-src 'mtp))
                                (sync-or-stash-mtp-non-mtp-post!
                                  planner d (and slot #t) out-accepted n-acc pos0-v
                                  (and (jacobi-device-driver-last-wave-ncmp? d) #t)
                                  mtp-was-cd?))
                              (when (and (eq? draft-src 'mtp) (fx>= eff-vn 2) (not s.mtp-b2-compiled?))
                                (set! s.mtp-b2-compiled? #t))
                              (when (and (eq? draft-src 'mtp) (fx> eff-vn 1))
                                (let ((was-cd? (jacobi-device-mtp-in-cooldown? d))
                                      (miss-b? (and spl-c? (pre-wired-expert-slab-driver? pdrv-r)
                                                    (fx> (pre-wired-expert-slab-driver-split-ind-sb-misses pdrv-r) sbm0-sp))))
                                  (jacobi-device-mtp-observe! d n-acc t-ver-us roi-cold? mtp-draft-us eff-vn miss-b?)
                                  (when (and has-m? (not was-cd?) (jacobi-device-mtp-in-cooldown? d)
                                             (.call RateDistortionContractMixin. mtp-cooldown-propagates-to-zero-gpu-aux? spl-c?))
                                    (speculative-roi-gate-sync-overram-infeasible!
                                      s.sx-roi-gate (speculative-roi-gate-skip-rem (jacobi-device-driver-mtp-roi-gate d))))))
                              (when (and has-m? (eq? draft-src 'other) (fx> eff-vn 1))
                                (let ((was-cd? (speculative-roi-gate-in-cooldown? s.sx-roi-gate)))
                                  (%pb-sx-roi-observe! s n-acc w-ms roi-cold? eff-vn)
                                  (when (and (not was-cd?) (speculative-roi-gate-in-cooldown? s.sx-roi-gate))
                                    (jacobi-device-mtp-sync-overram-infeasible!
                                      d (speculative-roi-gate-skip-rem s.sx-roi-gate)))))
                              ;; Zero-Lag Pre-Commit Silicon Entropy Sync (`PreCommitEntropySyncCalmEwmaAndRobustT1Law.lean`):
                              ;; runs immediately after GPU verify wait (`2 us` UMA read) and strictly BEFORE
                              ;; `dflash-engine-commit-wave!` so high-surprisal spikes suppress stale-entropy
                              ;; prefetch launches with zero lag while preserving `PO-3a` GPU-first commit order.
                              (when (dec.precommit-entropy-sync-dispatch (procedure? s.entropy-sync-fn) (fx> n-acc 0))
                                (s.entropy-sync-fn n-acc (emmu-kv-tree-state-acc-nodes (jacobi-device-driver-kv-tree d))))
                              ;; `PO-3a` (`gpuFirstCommitOrderValid`):
                              ;; Strictly enforce `roi-observe < dflash-commit < host-record-emitted`!
                              ;; Launches the GPU fused ground+prefetch CB BEFORE CPU `%pb-record-emitted!`
                              ;; so Metal GPU executes concurrently with host corpus updates, `stab`, `emit`, and `poll`.
                              (let ((obs-gpu-b (fx+ eff-vn jn)))
                                (when s.dflash-opt
                                  (dflash-engine-observe-cert-tau!
                                    s.dflash-opt obs-gpu-b w-ms
                                    (entropy-tree-governor-t1-ms-ewma s.entropy-gov)
                                    cold-tape?
                                    (if (pre-wired-expert-slab-driver? pdrv-r) crk -1))
                                  (when (eq? draft-src 'dflash)
                                    (dflash-engine-roi-observe!
                                      s.dflash-opt #t n-acc s.last-eagle-obs w-ms flush-ms cold-tape? eff-vn)))
                                (let ((t-gr0 (%now-us)))
                                  (when s.dflash-opt
                                    (let* ((acc (emmu-kv-tree-state-acc-nodes (jacobi-device-driver-kv-tree d)))
                                           (nxt-anc (if (fx> n-acc 0) (s32vector-ref out-accepted (fx- n-acc 1)) -1))
                                           (df-vlim (dec.horizon-commit-verify-cap df-vcap df-hw)))
                                      (dflash-engine-commit-wave! s.dflash-opt n-acc acc nxt-anc (eq? draft-src 'other) df-vlim)
                                      (dflash-engine-observe-emitted-oov! s.dflash-opt out-accepted n-acc)))
                                  (let ((gr-ms (if s.dflash-opt (fl/ (flmax 0.0 (fl- (%now-us) t-gr0)) 1000.0) 0.0)))
                                    (%pb-record-emitted! s cur-tok out-accepted n-acc 0 tj-hit?)
                                    (when tj-hit? (set! s.trace-jit-waves (fx+ s.trace-jit-waves 1)))
                                    (when s.eagle-opt
                                      (let ((acc (emmu-kv-tree-state-acc-nodes (jacobi-device-driver-kv-tree d))))
                                        (eagle-engine-commit-wave! s.eagle-opt acc out-accepted n-acc)))
                                    (when s.epistemic-ctx-opt (epistemic-context-bridge-observe-committed! s.epistemic-ctx-opt eff-vn out-accepted n-acc))
                                    (entropy-governor-observe-wave!
                                      s.entropy-gov obs-gpu-b n-acc w-ms
                                      (fl+ s.last-eagle-obs (fl+ flush-ms gr-ms))
                                      (cond (cold-tape? 0.0)
                                            (has-m? -1.0)
                                            (else (entropy-tree-governor-b1-bytes s.entropy-gov)))
                                      0.0 s.last-eagle-el)))))
                            (set! s.last-eagle-obs 0.0) (set! s.last-eagle-el 0.0)
                            (when (fx> jn 0)
                              (let* ((st (jacobi-device-driver-kv-tree d))
                                     (eff-n (emmu-kv-tree-state-eff-n st)) (eff-vc (fxmax 1 (fx- eff-n jn)))
                                     (etoks (emmu-kv-tree-state-eff-tokens st))
                                     (epars (emmu-kv-tree-state-eff-parents st))
                                     (preds (emmu-kv-tree-state-pred-tokens st)))
                                (do ((j 0 (fx+ j 1))) ((fx>= j jn))
                                  (let* ((si (fx+ eff-vc j)) (pi (s32vector-ref epars si)))
                                    (when (fx>= pi 0)
                                      (mb-pool-observe-pair! s.mb-pool (s32vector-ref etoks pi)
                                                             (s32vector-ref etoks si) (s32vector-ref preds si)))))))
                            (when (fx> br-cnt 0) (set! s.tree-branch-waves (fx+ s.tree-branch-waves 1)))
                            (when (jacobi-device-driver-last-wave-ncmp? d) (set! s.tree-branch-wins (fx+ s.tree-branch-wins 1)))
                            (set! s.accept-streak (if (or (fx>= n-acc 3) (and (fx= v-n 2) (fx= n-acc 2))) (fx+ s.accept-streak 1) 0))
                            (set! s.total-waves (fx+ s.total-waves 1)) (set! s.total-tokens (fx+ s.total-tokens n-acc))
                            (when pdrv-r (pre-wired-expert-slab-driver-maybe-midturn-promote! pdrv-r))
                            (values n-acc 0 (cond (tj-hit? 'trace-jit-wave) ((fx> ec-n 1) 'epistemic-ctx-wave) ((fx> br-cnt 0) 'tree-branch) (else 'linear-wave))))))))))))))))))))))))))

(.def (EpistemicWaveDriver. self [AlgorithmEngineBase.])
  feature-name: 'decode-epistemic-tree-grammar-cegar-moe-driver implementation-name: 'unified-r1-forced-multibranch-tree-cegar-sparse-moe-engine zero-ulp-exact?: #t
  create-pool: create-multi-branch-draft-pool build-tree-v!: jacobi-build-multibranch-tree-v! create-session: create-epistemic-wave-session
  seed-tokens!: pb-session-seed-tokens! attach-grammar!: pb-session-attach-grammar! try-r0-cst-reuse!: pb-session-try-r0-cst-reuse!
  step!: pb-session-step! flush!: pb-session-flush! stats: pb-session-stats)
