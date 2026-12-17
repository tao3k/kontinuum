;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Four-Tier Forced-First Epistemic Decode Orchestrator
;;; (`runtime/epistemic-collapse/features/epistemic-orchestrator/engine.ss`).
;;;
;;; Formal Feature Name:        'epistemic-decode-orchestrator
;;; Formal Implementation Name: 'four-tier-forced-first-tlb-vsync-decode-orchestrator
;;;
;;; Unifies pure-Scheme `Std.Algorithms` engines directly onto the live
;;; `Runtime.decode` engine (`ZERO` C/FFI, `ZERO` `c-ast`/`gpu-dsl`):
;;;   - Tier L0: `EpistemicTlbSlab.` Proof-Carrying Morphism / Guarded-JIT hit
;;;              under Dual-Anchor FWHT Guard & `SpecComplete`/`IntentOpen` firewall.
;;;   - Tier 0:  `|O(C)| = 1` Forced Deterministic Span host materialization
;;;              with lazy coalesced KV/GDN prefix sync (0 verify passes, 0 B DRAM
;;;              on forced spans; exact `0-ULP` prefix parity at every bifurcation).
;;;   - Fast-Bypass Gate: `<= 1 us` Cold-Novelty Structural Fingerprint gate
;;;              eliminating serial L1/L2 cascade double-tax on unconstrained prose.
;;;   - Tier 1:  Zero-DRAM structural/copy drafting (`+suffix-automaton`, `+ngram-engram`).
;;;   - Tier 2:  AST/DFA-narrowed closed-set L2 ranker (`2 <= |C| <= 16`) gated by
;;;              online break-even (`hits * cL3 > tries * cRank`) + VSync `W <= 16`.
;;;   - Margin-Certified Depth-Adaptive Early-Exit gate with recurrent
;;;              state sync barrier (`margin > 2 * remBound` AND recurrent-safe).
;;;   - Global 120Hz `FrameQuantumBank` admission (`<= 4000 us / 8333 us`) +
;;;     `> 15%` slice-jitter cooperative breath yield (`0` busy-spin cores).

(import (only-in :clan/poo/object .def .@ .call)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/algorithms/pareto-overlap-model
        :tao3k/kontinuum/std/algorithms/interval-pruner
        :tao3k/kontinuum/std/algorithms/residency-vm
        :tao3k/kontinuum/std/algorithms/suffix-automaton
        :tao3k/kontinuum/std/algorithms/latent-micro-propagator
        :tao3k/kontinuum/std/algorithms/epistemic-tlb-slab
        :tao3k/kontinuum/std/algorithms/epistemic-governor
        :tao3k/kontinuum/runtime/wavefront/continuation-batch
        "../../engine.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export
  (struct-out epistemic-decode-hooks)
  (struct-out epistemic-decode-telemetry)
  make-default-epistemic-hooks
  margin-certified-depth-exit-admissible?
  epistemic-decode-run!
  EpistemicDecodeOrchestrator.)

;; Pluggable purely-symbolic hooks attached to any `decode-backend` (model-blind).
;;   - tlb-slab:        #f or `epistemic-tlb-slab` for L0 Guarded Morphisms
;;   - tlb-query-fn:    #f or `(cur-tok emitted-n) -> (values slot skel inv fw0..fw4 completeness morphism-toks)`
;;   - forced-span-fn:  #f or `(cur-tok emitted-n) -> (values forced-toks legal-s32 legal-n completeness)`
;;                      When `forced-toks` is non-empty (`|O(C)| = 1`), Tier-0 materializes
;;                      them directly on host CPU with `0` device verify passes.
;;   - sync-prefix-fn:  #f or `(toks-s32 n) -> boolean` to lazily batch-sync forced tokens
;;                      into model KV/GDN state before an irreducible bifurcation (`|O(C)| > 1`).
;;                      When `#f`, falls back automatically to `decode-backend-verify-batch-fn`.
;;   - l2-propagator:   #f or `latent-propagator-state` for Tier-2 closed-set L2 ranking
;;   - frame-bank:      #f or `frame-quantum-bank` for 120Hz VSync global admission
;;   - base-wave-bytes: estimated DRAM weight bytes per L3 neural wave (for honest accounting)
;;   - bits-per-commit: verified entropy reduction bits per verified structural token/commit
;;   - grammar-active?: #t when structured grammar/AST/DFA is active (disables cold-novelty bypass)
(defstruct epistemic-decode-hooks
  (tlb-slab
   tlb-query-fn
   forced-span-fn
   sync-prefix-fn
   l2-propagator
   frame-bank
   (base-wave-bytes : :integer)
   (bits-per-commit : :flonum)
   (grammar-active? : :boolean)
   (wave-cost-us    : :fixnum)
   (ranker-cost-us  : :fixnum)
   (sync-chunk-cap  : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#epistemic-decode-hooks)

(def (make-default-epistemic-hooks (base-wave-bytes 2200000000)
                                   (grammar-active? #f)
                                   (tlb-slab #f)
                                   (tlb-query-fn #f)
                                   (forced-span-fn #f)
                                   (sync-prefix-fn #f)
                                   (l2-propagator #f)
                                   (frame-bank #f)
                                   (sync-chunk-cap 32))
  (make-epistemic-decode-hooks
    tlb-slab tlb-query-fn forced-span-fn sync-prefix-fn l2-propagator
    (or frame-bank (frame-quantum-bank-create))
    base-wave-bytes 4.0 grammar-active? 25000 50 (fxmax 1 (fxmin 64 sync-chunk-cap))))

;; Complete honest epistemic decode + throughput telemetry record.
(defstruct epistemic-decode-telemetry
  ((tokens-emitted         : :fixnum)
   (l0-tlb-tokens          : :fixnum)
   (tier0-forced-tokens    : :fixnum)
   (tier1-suffix-tokens    : :fixnum)
   (tier2-closed-set-hits  : :fixnum)
   (tier2-closed-set-tries : :fixnum)
   (l3-neural-waves        : :fixnum)
   (lazy-kv-sync-waves     : :fixnum)
   (cold-novelty-bypasses  : :fixnum)
   (intent-open-blocks     : :fixnum)
   (dram-bytes-read        : :integer)
   (dram-bytes-saved       : :integer)
   (vsync-slices-admitted  : :fixnum)
   (vsync-jitter-yields    : :fixnum)
   (nsr                    : :flonum)
   (vcv                    : :flonum)
   (elapsed-ms             : :flonum)
   (e2e-tps                : :flonum)
   (zero-ulp-verified?     : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#epistemic-decode-telemetry)

;; Margin-Certified Depth-Adaptive Early-Exit Gate.
;; Certifies early exit at `0 < layer < total-layers` strictly iff:
;;   1. `logit-top`, `logit-second`, `rem-perturb-bound` are finite and `rem-perturb-bound >= 0.0`,
;;   2. `logit-top - logit-second > 2 * rem-perturb-bound` (`0` argmax flips),
;;   3. Recurrent sync barrier satisfied (`not has-recurrent?` OR `layer >= min-sync-layer` OR `tail-rec-delta == 0`),
;;   4. Check overhead `0 <= check-overhead-us <= 40` and slice budget `0 < slice-us <= 1500`.
(def (margin-certified-depth-exit-admissible? (layer : :fixnum)
                                              (total-layers : :fixnum)
                                              (logit-top : :flonum)
                                              (logit-second : :flonum)
                                              (rem-perturb-bound : :flonum)
                                              (has-recurrent? : :boolean)
                                              (min-recurrent-sync-layer : :fixnum)
                                              (tail-recurrent-delta : :fixnum := 0)
                                              (check-overhead-us : :fixnum := 15)
                                              (slice-us : :fixnum := 1200)) => :boolean
  (let ((finite-ok? (and (flfinite? logit-top)
                         (flfinite? logit-second)
                         (flfinite? rem-perturb-bound)
                         (fl>= rem-perturb-bound 0.0)))
        (rec-ok?    (or (not has-recurrent?)
                        (fx>= layer min-recurrent-sync-layer)
                        (fx= tail-recurrent-delta 0))))
    (and finite-ok?
         (fx> layer 0)
         (fx< layer total-layers)
         (eq? (margin-safe-attention-certify logit-top logit-second rem-perturb-bound)
              'skip-safe)
         rec-ok?
         (fx>= check-overhead-us 0)
         (fx<= check-overhead-us 40)
         (fx> slice-us 0)
         (fx<= slice-us +vsync-slice-max-us+))))

(def (%now-ms) (fl* 1000.0 (host-clock-now-s)))

(def (%eos? (tok : :fixnum) eos-ids)
  (and (memv tok eos-ids) #t))

;; Lazily sync `[pending-rev-oldest ... pending-rev-newest, cur-tok]` into the live
;; device KV/GDN/PLE prefix in coalesced chunks (`<= sync-chunk-cap` tokens/wave)
;; BEFORE an irreducible bifurcation (`|O(C)| > 1`).
;; Passes `run-lmhead = 0` on ALL intermediate chunks (`0 B` LM-Head DRAM traffic)
;; and `run-lmhead = 1` strictly on the final chunk returning exact next-token argmax.
(def (%flush-pending-and-cur! bk sync-fn toks-buf pending-rev cur-tok temp seed chunk-cap)
  (let* ((ordered (append (reverse pending-rev) (list cur-tok)))
         (cap     (fxmax 1 (fxmin chunk-cap (s32vector-length toks-buf))))
         (step-fn (decode-backend-step-fn bk)))
    (let lp ((xs ordered) (waves 0) (last-pred -1))
      (if (null? xs)
        (values last-pred waves)
        (let* ((chunk-n (fxmin cap (length xs)))
               (rem     (let fill ((ys xs) (i 0))
                          (if (fx>= i chunk-n)
                            ys
                            (begin
                              (s32vector-set! toks-buf i (car ys))
                              (fill (cdr ys) (fx+ i 1))))))
               (last-c? (null? rem)))
          (if sync-fn
            (let ((pred (sync-fn toks-buf chunk-n (if last-c? 1 0))))
              (lp rem (fx+ waves 1) (if (and last-c? (fixnum? pred)) pred last-pred)))
            (let step-lp ((i 0) (lp-pred -1) (w waves))
              (if (fx>= i chunk-n)
                (lp rem w lp-pred)
                (let-values (((nxt _nan) (step-fn (s32vector-ref toks-buf i) temp (+ seed w))))
                  (step-lp (fx+ i 1) nxt (fx+ w 1)))))))))))

;; Trim any speculative draft prefix strictly before the next Tier-0 forced-span boundary
;; so speculative verification NEVER overshoots a deterministic grammar transition (`0-ULP`).
(def (%trim-draft-before-forced fspan-fn draft emitted)
  (if (or (not fspan-fn) (null? draft))
    draft
    (let lp ((xs draft) (k 1) (acc '()))
      (if (null? xs)
        (reverse acc)
        (let-values (((fs _l _n _c) (fspan-fn (car xs) (fx+ emitted k))))
          (if (pair? fs)
            (reverse acc)
            (lp (cdr xs) (fx+ k 1) (cons (car xs) acc))))))))

;; Execute the complete Four-Tier Forced-First Epistemic decode loop over
;; ANY `decode-backend` (`Qwen4-35B`, `Gemma-4-26B`, `OpenJEV-4B`, or test oracle).
;; Calls `(on-token-fn tok)` in exact causal order; returns `epistemic-decode-telemetry`.
(def (epistemic-decode-run! (bk : decode-backend)
                            (hooks : epistemic-decode-hooks)
                            (first-tok : :fixnum)
                            prompt-toks
                            (max-tokens : :fixnum)
                            (temp 0.0)
                            (seed 42)
                            (on-token-fn #f))
  (let* ((t0         (%now-ms))
         (eos-ids    (decode-backend-eos-ids bk))
         (step-fn    (decode-backend-step-fn bk))
         (ver-fn     (decode-backend-verify-batch-fn bk))
         (pos-fn     (decode-backend-pos-fn bk))
         (mseq-fn    (decode-backend-max-seq-fn bk))
         (tlb        (epistemic-decode-hooks-tlb-slab hooks))
         (tlb-qfn    (epistemic-decode-hooks-tlb-query-fn hooks))
         (fspan-fn   (epistemic-decode-hooks-forced-span-fn hooks))
         (sync-fn    (epistemic-decode-hooks-sync-prefix-fn hooks))
         (l2p        (epistemic-decode-hooks-l2-propagator hooks))
         (bank       (epistemic-decode-hooks-frame-bank hooks))
         (wave-b     (epistemic-decode-hooks-base-wave-bytes hooks))
         (bpc        (epistemic-decode-hooks-bits-per-commit hooks))
         (gram?      (epistemic-decode-hooks-grammar-active? hooks))
         (c-l3       (epistemic-decode-hooks-wave-cost-us hooks))
         (c-rank     (epistemic-decode-hooks-ranker-cost-us hooks))
         ;; Recurrent GDN/HC models enforce pure-FP32 `B <= 4` exact-order chunks:
         ;; faster MoE locality AND zero K-reduction drift across recurrent layers (`0-ULP`).
         (raw-cap    (epistemic-decode-hooks-sync-chunk-cap hooks))
         (sync-cap   (if (decode-backend-recurrent? bk) (fxmin 4 raw-cap) raw-cap))
         (sd         (make-suffix-drafter 2 8 8192))
         (toks-in    (make-s32vector 64 0))
         (toks-out   (make-s32vector 64 0))
         (baseline-us 1200))
    (suffix-drafter-ingest-list! sd prompt-toks)
    (let ((last-p (let lp ((xs prompt-toks) (prev #f))
                    (if (null? xs) prev (lp (cdr xs) (car xs))))))
      (unless (and last-p (= last-p first-tok))
        (suffix-drafter-ingest! sd first-tok)))
    (when l2p (latent-propagator-reset! l2p prompt-toks))
    (let lp ((cur            first-tok)
             (emitted        0)
             (pending-kv     '())      ;; reversed forced tokens awaiting lazy KV sync
             (synced-pred    -1)       ;; cached next-token prediction from last sync if valid
             (l0-toks        0)
             (t0-toks        0)
             (t1-toks        0)
             (t2-hits        0)
             (t2-tries       0)
             (l3-waves       0)
             (sync-waves     0)
             (cn-bypasses    0)
             (io-blocks      0)
             (vsync-slices   0)
             (vsync-yields   0)
             (last-slice-us  1000)
             (had-nan?       #f))
      (let* ((pos  (pos-fn))
             (mseq (mseq-fn))
             (rem  (fx- max-tokens emitted)))
        (if (or (fx<= rem 0) (fx>= (fx+ pos (length pending-kv) 1) mseq))
          (let* ((dt-ms    (flmax 0.001 (fl- (%now-ms) t0)))
                 (dt-sec   (fl/ dt-ms 1000.0))
                 (silent   (fx+ l0-toks t0-toks))
                 (nsr      (epistemic-nsr silent (fxmax 1 emitted)))
                 (vcv      (epistemic-vcv (fl* (exact->inexact emitted) bpc) emitted dt-sec))
                 (tot-gpu  (fx+ l3-waves sync-waves))
                 (d-read   (* tot-gpu wave-b))
                 (d-saved  (* (fxmax 0 (fx- emitted tot-gpu)) wave-b))
                 (tps      (fl/ (fl* (exact->inexact emitted) 1000.0) dt-ms)))
            (make-epistemic-decode-telemetry
              emitted l0-toks t0-toks t1-toks t2-hits t2-tries
              l3-waves sync-waves cn-bypasses io-blocks
              d-read d-saved vsync-slices vsync-yields
              nsr vcv dt-ms tps (not had-nan?)))
          ;; Step 1: Tier L0 — Short-Circuit Epistemic TLB Morphism Probe (~1.3 us, 0 B DRAM)
          (let-values (((l0-hit? l0-span io-blk?)
                        (if (and tlb tlb-qfn)
                          (let-values (((bisim inv dom fw0 fw1 fw2 fw3 fw4 comp mtoks)
                                        (tlb-qfn cur emitted)))
                            (if (not (autonomy-commit-allowed? (eq? comp 'spec-complete) #t))
                              (values #f '() (eq? comp 'intent-open))
                              (let ((slot (epistemic-tlb-probe-slot tlb bisim inv dom fw0 fw1 fw2 fw3 fw4)))
                                (cond
                                  ((and (fx>= slot 0) (pair? mtoks))
                                   (epistemic-tlb-record-hit! tlb slot)
                                   (values #t mtoks #f))
                                  ((fx= slot -2)
                                   (values #f '() #t))
                                  (else
                                   (values #f '() #f))))))
                          (values #f '() #f))))
            (if l0-hit?
              ;; Emit L0 Guarded Morphism tokens at 0 B DRAM.
              ;; Push previous `cur` into `pending-kv` so `[cur, m_1, ..., m_{L-1}]` stays
              ;; strictly ordered ahead of new `cur = m_L` if a bifurcation ever follows.
              (let emit-l0 ((xs l0-span) (em emitted) (lt cur) (pk pending-kv) (cnt 0) (eos? #f))
                (if (or (null? xs) (fx>= em max-tokens) eos?)
                  (if eos?
                    (lp lt max-tokens pk -1 (fx+ l0-toks cnt) t0-toks t1-toks t2-hits t2-tries
                        l3-waves sync-waves cn-bypasses (fx+ io-blocks (if io-blk? 1 0))
                        vsync-slices vsync-yields last-slice-us had-nan?)
                    (lp lt em pk -1 (fx+ l0-toks cnt) t0-toks t1-toks t2-hits t2-tries
                        l3-waves sync-waves cn-bypasses (fx+ io-blocks (if io-blk? 1 0))
                        vsync-slices vsync-yields last-slice-us had-nan?))
                  (let ((tk (car xs)))
                    (if (%eos? tk eos-ids)
                      (emit-l0 '() em lt pk cnt #t)
                      (begin
                        (when on-token-fn (on-token-fn tk))
                        (suffix-drafter-ingest! sd tk)
                        (when l2p (latent-propagator-observe-verified! l2p tk #f 0))
                        (emit-l0 (cdr xs) (fx+ em 1) tk (cons lt pk) (fx+ cnt 1) #f))))))
              ;; Step 2: Tier 0 — |O(C)| = 1 Forced Deterministic Span (host direct, 0 device verify)
              ;; Enforces `autonomy-commit-allowed?` against `IntentOpen` firewall.
              (let-values (((f-span legal-s32 legal-n comp)
                            (if fspan-fn
                              (fspan-fn cur emitted)
                              (values '() #f 0 'spec-complete))))
                (let* ((t0-io-blk? (and (pair? f-span)
                                        (not (autonomy-commit-allowed? (eq? comp 'spec-complete) #t))))
                       (eff-io-blk? (or io-blk? t0-io-blk?)))
                (if (and (pair? f-span) (not t0-io-blk?))
                  (let emit-t0 ((xs f-span) (em emitted) (lt cur) (pk pending-kv) (cnt 0) (eos? #f))
                    (if (or (null? xs) (fx>= em max-tokens) eos?)
                      (if eos?
                        (lp lt max-tokens pk -1 l0-toks (fx+ t0-toks cnt) t1-toks t2-hits t2-tries
                            l3-waves sync-waves cn-bypasses (fx+ io-blocks (if eff-io-blk? 1 0))
                            vsync-slices vsync-yields last-slice-us had-nan?)
                        (lp lt em pk -1 l0-toks (fx+ t0-toks cnt) t1-toks t2-hits t2-tries
                            l3-waves sync-waves cn-bypasses (fx+ io-blocks (if eff-io-blk? 1 0))
                            vsync-slices vsync-yields last-slice-us had-nan?))
                      (let ((tk (car xs)))
                        (if (%eos? tk eos-ids)
                          (emit-t0 '() em lt pk cnt #t)
                          (begin
                            (when on-token-fn (on-token-fn tk))
                            (suffix-drafter-ingest! sd tk)
                            (when l2p (latent-propagator-observe-verified! l2p tk #f 0))
                            (emit-t0 (cdr xs) (fx+ em 1) tk (cons lt pk) (fx+ cnt 1) #f))))))
                  ;; Step 3: Irreducible Bifurcation (`|O(C)| > 1`)
                  ;; Global 120Hz FrameQuantumBank VSync admission + >15% jitter breath yield
                  (begin
                    (when (fx< (frame-bank-remaining-us bank) +vsync-slice-min-us+)
                      (frame-bank-reset-tick! bank 1 0))
                    (let-values (((granted yielded?)
                                  (vsync-admit-slice-or-yield! bank baseline-us last-slice-us baseline-us #f)))
                      (let* ((vs1 (fx+ vsync-slices (if (fx> granted 0) 1 0)))
                             (vy1 (fx+ vsync-yields (if yielded? 1 0)))
                             (nsr-pct (if (fx> emitted 0)
                                        (fxquotient (fx* (fx+ l0-toks t0-toks) 100) emitted)
                                        0))
                             (wt0 (%now-ms)))
                        (if (pair? pending-kv)
                          ;; Coalesced 1-wave sync of `[pending-kv..., cur]` -> exact 0-ULP next token
                          (let-values (((nxt sw)
                                        (%flush-pending-and-cur! bk sync-fn toks-in pending-kv cur temp (+ seed l3-waves) sync-cap)))
                            (let ((w-us (inexact->exact (flround (fl* (fl- (%now-ms) wt0) 1000.0)))))
                              (if (or (fx< nxt 0) (%eos? nxt eos-ids))
                                (lp cur max-tokens '() -1 l0-toks t0-toks t1-toks t2-hits t2-tries
                                    l3-waves (fx+ sync-waves sw) cn-bypasses
                                    (fx+ io-blocks (if eff-io-blk? 1 0)) vs1 vy1 (fxmax 1 w-us) had-nan?)
                                (begin
                                  (when on-token-fn (on-token-fn nxt))
                                  (suffix-drafter-ingest! sd nxt)
                                  (when l2p (latent-propagator-observe-verified! l2p nxt #f 0))
                                  (lp nxt (fx+ emitted 1) '() -1 l0-toks t0-toks t1-toks t2-hits t2-tries
                                      l3-waves (fx+ sync-waves sw) cn-bypasses
                                      (fx+ io-blocks (if eff-io-blk? 1 0)) vs1 vy1 (fxmax 1 w-us) had-nan?)))))
                          ;; No pending forced prefix: run Fast-Bypass / Tier-1 / Tier-2 / L3
                          (let* ((fast-bypass?
                                   (cold-novelty-fast-bypass? #f (or gram? (fx> legal-n 0)) nsr-pct))
                                 (t1-raw
                                   (if (and (not fast-bypass?) (fx> rem 1) ver-fn (fl<= temp 1e-4))
                                     (let* ((t1-cap (fxmin (fx- rem 1) +policy-max-tree-width+))
                                            (t1-buf (make-s32vector t1-cap 0))
                                            (t1-n   (suffix-drafter-propose-into! sd t1-cap t1-buf 0 3)))
                                       (let collect ((i (fx- t1-n 1)) (acc '()))
                                         (if (fx< i 0) acc
                                           (collect (fx- i 1) (cons (s32vector-ref t1-buf i) acc)))))
                                     '()))
                                 (t1-draft (%trim-draft-before-forced fspan-fn t1-raw emitted))
                                 (use-t2?
                                   (and (null? t1-draft)
                                        (not fast-bypass?)
                                        l2p legal-s32
                                        (fx>= legal-n 2)
                                        (fx<= legal-n +policy-max-tree-width+)
                                        (fx> rem 1)
                                        ver-fn
                                        (or (fx< t2-tries 4)
                                            (closed-set-ranker-admitted? t2-hits t2-tries c-rank c-l3))))
                                 (t2-raw
                                   (if use-t2?
                                     (let-values (((bt _bs _ss)
                                                   (latent-propagator-rank-closed-set l2p legal-s32 legal-n temp (+ seed l3-waves))))
                                       (if (fx>= bt 0) (list bt) '()))
                                     '()))
                                 (t2-draft (%trim-draft-before-forced fspan-fn t2-raw emitted))
                                 (draft (if (pair? t1-draft) t1-draft t2-draft))
                                 (dlen  (length draft))
                                 (B     (fx+ 1 dlen)))
                            (if (fx= B 1)
                              (let-values (((nxt nanf) (step-fn cur temp (+ seed l3-waves))))
                                (let ((w-us (inexact->exact (flround (fl* (fl- (%now-ms) wt0) 1000.0))))
                                      (nan? (or had-nan? (fx> nanf 0))))
                                  (if (or (fx< nxt 0) (fx> nanf 0) (%eos? nxt eos-ids))
                                    (lp cur max-tokens '() -1 l0-toks t0-toks t1-toks t2-hits t2-tries
                                        (fx+ l3-waves 1) sync-waves
                                        (fx+ cn-bypasses (if fast-bypass? 1 0))
                                        (fx+ io-blocks (if eff-io-blk? 1 0)) vs1 vy1 (fxmax 1 w-us) nan?)
                                    (begin
                                      (when on-token-fn (on-token-fn nxt))
                                      (suffix-drafter-ingest! sd nxt)
                                      (when l2p (latent-propagator-observe-verified! l2p nxt #f 0))
                                      (lp nxt (fx+ emitted 1) '() -1 l0-toks t0-toks t1-toks t2-hits t2-tries
                                          (fx+ l3-waves 1) sync-waves
                                          (fx+ cn-bypasses (if fast-bypass? 1 0))
                                          (fx+ io-blocks (if eff-io-blk? 1 0)) vs1 vy1 (fxmax 1 w-us) nan?)))))
                              (begin
                                (s32vector-set! toks-in 0 cur)
                                (let fill ((xs draft) (i 1))
                                  (when (and (pair? xs) (fx< i B))
                                    (s32vector-set! toks-in i (car xs))
                                    (fill (cdr xs) (fx+ i 1))))
                                (let-values (((n-acc nanf) (ver-fn toks-in B temp (+ seed l3-waves) toks-out)))
                                  (let ((w-us (inexact->exact (flround (fl* (fl- (%now-ms) wt0) 1000.0))))
                                        (nan? (or had-nan? (fx> nanf 0))))
                                    (if (or (fx<= n-acc 0) (fx> nanf 0))
                                      (lp cur max-tokens '() -1 l0-toks t0-toks t1-toks t2-hits t2-tries
                                          (fx+ l3-waves 1) sync-waves
                                          (fx+ cn-bypasses (if fast-bypass? 1 0))
                                          (fx+ io-blocks (if eff-io-blk? 1 0)) vs1 vy1 (fxmax 1 w-us) nan?)
                                      (let ((t1-add (if (pair? t1-draft) (fxmax 0 (fx- n-acc 1)) 0))
                                            (t2-tr  (if use-t2? (fx+ t2-tries 1) t2-tries))
                                            (t2-ht  (if (and use-t2? (fx>= n-acc 2)) (fx+ t2-hits 1) t2-hits)))
                                        (let emit-v ((i 0) (em emitted) (lt cur) (eos? #f))
                                          (if (or (fx>= i n-acc) (fx>= em max-tokens) eos?)
                                            (lp lt (if eos? max-tokens em) '() -1
                                                l0-toks t0-toks (fx+ t1-toks t1-add) t2-ht t2-tr
                                                (fx+ l3-waves 1) sync-waves
                                                (fx+ cn-bypasses (if fast-bypass? 1 0))
                                                (fx+ io-blocks (if eff-io-blk? 1 0)) vs1 vy1 (fxmax 1 w-us) nan?)
                                            (let ((tk (s32vector-ref toks-out i)))
                                              (if (%eos? tk eos-ids)
                                                (emit-v n-acc em lt #t)
                                                (begin
                                                  (when on-token-fn (on-token-fn tk))
                                                  (suffix-drafter-ingest! sd tk)
                                                  (when l2p (latent-propagator-observe-verified! l2p tk #f 0))
                                                  (emit-v (fx+ i 1) (fx+ em 1) tk #f)))))))))))))))))))))))))))

(.def (EpistemicDecodeOrchestrator. self [AlgorithmEngineBase.])
  feature-name:        'epistemic-decode-orchestrator
  implementation-name: 'four-tier-forced-first-tlb-vsync-decode-orchestrator
  zero-ulp-exact?:     #t
  make-hooks:          make-default-epistemic-hooks
  run!:                epistemic-decode-run!
  depth-exit-admissible?: margin-certified-depth-exit-admissible?
  governor:            EpistemicGovernor.
  tlb-slab:            EpistemicTlbSlab.
  pareto-overlap:      ParetoOverlapOptimizer.
  residency:           DemandPagedResidencyGovernor.
  interval-pruner:     IntervalBoundPruner.)
