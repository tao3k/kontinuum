;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/epistemic-collapse/epistemic-context-wave-coupling
;;;
;;; Constitutional Law 15 — Runtime Decode Wave Bridge for Defeat-Fenced
;;; `EpistemicContextDrafter.` + Context-Seeded `ExactBitplaneLmHeadPruner.`.
;;;
;;; Connects `reasoning/temporal-causality/epistemic-context-drafter.ss` cleanly
;;; into `EpistemicWaveDriver.`, `EpistemicChatSession.`, and
;;; `EpistemicChatCausalCutSession.` with zero C/FFI, zero prompts, and strict
;;; `0-ULP` GPU verification (`BaseSingleStreamBpatAndEpistemicDraftSafety.lean`).

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-context-drafter
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-fact-skeleton-drafter
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/exact-lmhead-pruner
        "trace-jit-wave-coupling.ss")

(export
  (struct-out epistemic-context-wave-bridge)
  create-epistemic-context-wave-bridge
  epistemic-context-bridge-reset!
  epistemic-context-bridge-clear-corpus!
  epistemic-context-bridge-seed-prompt!
  epistemic-context-bridge-seed-grounded-nodes!
  epistemic-context-bridge-seed-focal-facts!
  epistemic-context-bridge-set-thought-delimiters!
  epistemic-context-bridge-begin-turn!
  epistemic-context-bridge-seed-pruner!
  epistemic-context-bridge-propose-wave!
  epistemic-context-bridge-propose-if-longer!
  epistemic-context-bridge-observe-committed!
  epistemic-context-bridge-export-trajectories
  epistemic-context-bridge-admit-trajectories!
  epistemic-context-bridge-stats
  EpistemicContextWaveBridge.)

(defstruct epistemic-context-wave-bridge
  ((drafter      : epistemic-context-drafter)
   (vocab-size   : :fixnum)
   (pruner-opt   : :t)
   (pruner-seeds-applied : :fixnum)
   (fact-drafter : epistemic-fact-skeleton-drafter))
  transparent: #t
  final: #t)

(def (create-epistemic-context-wave-bridge
       prog
       pruner-opt:    (pruner-opt #f)
       active-tenant: (active-tenant : :string := "default")
       rarity-cap:    (rarity-cap : :fixnum := +epistemic-drafter-default-rarity-cap+)
       max-chain:     (max-chain : :fixnum := +epistemic-drafter-default-max-chain+))
  => epistemic-context-wave-bridge
  (let* ((fp      (trace-jit-model-fingerprint-from-graph prog))
         (has-r?  (and prog (gpu-prog-has-recurrent? prog) #t))
         (has-m?  (and prog (gpu-program-has-moe? prog) #t))
         (vsz     (if prog (gpu-prog-vocab-size prog) 0))
         (drafter (create-epistemic-context-drafter
                    fp active-tenant: active-tenant
                    has-rec?: has-r? has-moe?: has-m?
                    rarity-cap: rarity-cap max-chain: max-chain))
         (fdrafter (create-epistemic-fact-skeleton-drafter
                     active-tenant: active-tenant
                     has-rec?: has-r? has-moe?: has-m?)))
    (make-epistemic-context-wave-bridge
      drafter vsz
      (and (exact-lmhead-pruner? pruner-opt) pruner-opt)
      0 fdrafter)))

(def (epistemic-context-bridge-clear-corpus! (br : epistemic-context-wave-bridge)) => :void
  (epistemic-context-drafter-clear-corpus! (epistemic-context-wave-bridge-drafter br))
  (epistemic-fact-skeleton-reset! (epistemic-context-wave-bridge-fact-drafter br)))

(def (epistemic-context-bridge-reset! (br : epistemic-context-wave-bridge)) => :void
  (epistemic-context-drafter-reset! (epistemic-context-wave-bridge-drafter br))
  (epistemic-fact-skeleton-reset! (epistemic-context-wave-bridge-fact-drafter br)))

(def (epistemic-context-bridge-begin-turn! (br : epistemic-context-wave-bridge)) => :void
  (epistemic-fact-skeleton-begin-turn! (epistemic-context-wave-bridge-fact-drafter br)))

(def (epistemic-context-bridge-set-thought-delimiters!
       (br : epistemic-context-wave-bridge) (open-tok : :fixnum) (close-tok : :fixnum)) => :void
  (epistemic-fact-skeleton-set-thought-delimiters!
    (epistemic-context-wave-bridge-fact-drafter br) open-tok close-tok))

;; Push sanitized `< V` rare-entity + recent context seeds into `ExactBitplaneLmHeadPruner.`
;; (`Theorems CD-3b/3c`: raises lower bound `gamma <= max_v z_v` without EVER pruning true argmax!).
(def (epistemic-context-bridge-seed-pruner! (br : epistemic-context-wave-bridge)
                                            (extra-toks : :list := '())) => :fixnum
  (using (b br :- epistemic-context-wave-bridge)
    (if (not (and b.pruner-opt (exact-lmhead-pruner-q6k? b.pruner-opt)))
      0
      (let* ((sal   (epistemic-context-drafter-extract-salient-seeds b.drafter b.vocab-size 64))
             (clean (epistemic-sanitize-pruner-seeds b.vocab-size (append extra-toks sal) 64)))
        (when (pair? clean)
          (exact-lmhead-pruner-update-seeds! b.pruner-opt clean)
          (set! b.pruner-seeds-applied (fx+ b.pruner-seeds-applied 1)))
        (length clean)))))

;; Index the active turn's prompt tokens into `EpistemicContextDrafter.` + seed pruner!
(def (epistemic-context-bridge-seed-prompt! (br : epistemic-context-wave-bridge)
                                            prompt-toks
                                            clear-prev?: (clear-prev? : :boolean := #f)) => :fixnum
  (using (b br :- epistemic-context-wave-bridge)
    (when clear-prev? (epistemic-context-drafter-clear-corpus! b.drafter))
    (let ((n (epistemic-context-drafter-index-tokens! b.drafter prompt-toks sync-ring?: #t)))
      (epistemic-context-bridge-seed-pruner! b)
      n)))

;; Index a list of structured grounded nodes `(list (vector tenant defeated? shadowed? toks) ...)`
;; strictly through `DefeatClosure` & Tenant Fence (`Theorem CD-1a`), then seed pruner!
(def (epistemic-context-bridge-seed-grounded-nodes! (br : epistemic-context-wave-bridge)
                                                    (active-tenant : :string)
                                                    (node-specs : :list)
                                                    clear-prev?: (clear-prev? : :boolean := #t))
  => :fixnum
  (using (b br :- epistemic-context-wave-bridge)
    (when clear-prev? (epistemic-context-drafter-clear-corpus! b.drafter))
    (set! (epistemic-context-drafter-active-tenant b.drafter) active-tenant)
    (let lp ((xs node-specs) (admitted 0))
      (if (null? xs)
        (begin
          (epistemic-context-bridge-seed-pruner! b)
          admitted)
        (let* ((v (:- (car xs) :vector))
               (ok? (epistemic-context-drafter-index-node!
                      b.drafter
                      (:- (vector-ref v 0) :string)
                      (:- (vector-ref v 1) :boolean)
                      (:- (vector-ref v 2) :boolean)
                      (vector-ref v 3))))
          (lp (cdr xs) (if ok? (fx+ admitted 1) admitted)))))))

;; Law 34 (`FG-1c`): Seed defeat-fenced & tenant-fenced focal Org/GQL fact spans
;; `(list (vector tenant focal? defeated? shadowed? raw-text) ...)` into `FactSkeletonDrafter.`!
(def (epistemic-context-bridge-seed-focal-facts!
       (br : epistemic-context-wave-bridge)
       (active-tenant : :string)
       (focal-specs : :list)
       (encode-fn : :procedure)
       clear-prev?: (clear-prev? : :boolean := #t)) => :fixnum
  (using (b br :- epistemic-context-wave-bridge)
    (when clear-prev? (epistemic-fact-skeleton-reset! b.fact-drafter))
    (set! (epistemic-fact-skeleton-drafter-active-tenant b.fact-drafter) active-tenant)
    (let lp ((xs focal-specs) (admitted 0))
      (if (null? xs)
        admitted
        (let* ((v (:- (car xs) :vector))
               (ok? (epistemic-fact-skeleton-index-focal-node!
                      b.fact-drafter
                      (:- (vector-ref v 0) :string)
                      (:- (vector-ref v 1) :boolean)
                      (:- (vector-ref v 2) :boolean)
                      (:- (vector-ref v 3) :boolean)
                      (:- (vector-ref v 4) :string)
                      encode-fn)))
          (lp (cdr xs) (if ok? (fx+ admitted 1) admitted)))))))

(def (epistemic-context-bridge-propose-wave! (br : epistemic-context-wave-bridge)
                                             (cur-tok : :fixnum)
                                             (out-toks : :s32vector)
                                             (out-pars : :s32vector)
                                             (wave-cap : :fixnum))
  (using (b br :- epistemic-context-wave-bridge)
    (let-values (((fn fbr fsrc)
                  (epistemic-fact-skeleton-propose-tree!
                    b.fact-drafter cur-tok out-toks out-pars wave-cap)))
      (if (fx> fn 1)
        (values fn fbr 2 fsrc)
        (epistemic-context-drafter-propose-tree!
          b.drafter cur-tok out-toks out-pars wave-cap)))))

;; Law 37 (`EG-1d`): Anti-shadowing probe — overwrites `out-toks`/`out-pars` ONLY when
;; `FactSkeletonDrafter.` produces strictly more tokens than a shallow `SuffixTreeDrafter.` match!
(def (epistemic-context-bridge-propose-if-longer!
       (br : epistemic-context-wave-bridge)
       (cur-tok : :fixnum)
       (out-toks : :s32vector)
       (out-pars : :s32vector)
       (wave-cap : :fixnum)
       (min-beat-n : :fixnum))
  (using (b br :- epistemic-context-wave-bridge)
    (let* ((lim (fxmin wave-cap (fxmin (s32vector-length out-toks) (s32vector-length out-pars))))
           (st  (make-s32vector (fxmax 2 lim) 0))
           (sp  (make-s32vector (fxmax 2 lim) -1)))
      (let-values (((fn fbr fsrc) (epistemic-fact-skeleton-propose-tree! b.fact-drafter cur-tok st sp lim)))
        (if (fx> fn min-beat-n)
          (begin
            (do ((i 0 (fx+ i 1))) ((fx>= i fn))
              (s32vector-set! out-toks i (s32vector-ref st i))
              (s32vector-set! out-pars i (s32vector-ref sp i)))
            (values fn fbr 2 fsrc))
          (values 1 0 0 'none))))))

(def (epistemic-context-bridge-observe-committed! (br : epistemic-context-wave-bridge)
                                                  (proposed-n : :fixnum)
                                                  (out-accepted : :s32vector)
                                                  (n-acc : :fixnum)) => :void
  (using (b br :- epistemic-context-wave-bridge)
    (epistemic-fact-skeleton-observe-committed! b.fact-drafter out-accepted n-acc)
    (epistemic-context-drafter-record-outcome! b.drafter proposed-n n-acc out-accepted)
    (do ((i 0 (fx+ i 1))) ((fx>= i n-acc))
      (epistemic-context-drafter-observe-token! b.drafter (s32vector-ref out-accepted i))))
  (void))

(def (epistemic-context-bridge-export-trajectories (br : epistemic-context-wave-bridge)) => :list
  (epistemic-context-drafter-export-trajectories (epistemic-context-wave-bridge-drafter br)))

(def (epistemic-context-bridge-admit-trajectories! (br : epistemic-context-wave-bridge)
                                                   (carts : :list)) => :fixnum
  (epistemic-context-drafter-admit-trajectories! (epistemic-context-wave-bridge-drafter br) carts))

(def (epistemic-context-bridge-stats (br : epistemic-context-wave-bridge)) => :list
  (using (b br :- epistemic-context-wave-bridge)
    (cons (cons 'pruner-seeds-applied b.pruner-seeds-applied)
          (cons (cons 'fact-skeleton (epistemic-fact-skeleton-stats b.fact-drafter))
                (epistemic-context-drafter-stats b.drafter)))))

(.def (EpistemicContextWaveBridge. self [AlgorithmEngineBase.])
  feature-name:        'law15-epistemic-context-wave-bridge
  implementation-name: 'defeat-fenced-context-drafter-and-seeded-pruner-bridge
  zero-ulp-exact?:     #t
  create:              create-epistemic-context-wave-bridge
  seed-prompt!:        epistemic-context-bridge-seed-prompt!
  seed-grounded!:      epistemic-context-bridge-seed-grounded-nodes!
  propose-wave!:       epistemic-context-bridge-propose-wave!
  observe-committed!:  epistemic-context-bridge-observe-committed!
  stats:               epistemic-context-bridge-stats)
