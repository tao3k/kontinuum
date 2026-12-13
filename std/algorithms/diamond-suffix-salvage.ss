;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Yuanxu `Std.Algorithms` Engine: Language-Blind POO Diamond
;;; Reconvergence & Hot Suffix Salvage (`std/algorithms/diamond-suffix-salvage.ss`).
;;;
;;; Formal Feature Name:        'diamond-suffix-salvage
;;; Formal Implementation Name: 'native-c4-diamond-hot-suffix-salvage-composer
;;;
;;; Architectural Properties:
;;;   - ZERO C/FFI imports, ZERO `c-ast`/`gpu-dsl` imports, ZERO upward runtime imports.
;;;   - 100% language-blind: accepts opaque integer token IDs only.
;;;   - Diamond linearization delegates directly to Gerbil's native `:gerbil/runtime/c3`
;;;     `c4-linearize*` so the shared root prototype is visited strictly once.
;;;   - Cross-token UTF byte-phase verification delegates to `std/algorithms/utf-bpe-normalizer.ss`.
;;;   - Strict zero-ULP invariant: when `strict-zero-ulp?` is `#t`, `reuse-shifted-state?`
;;;     is unconditionally `#f` (grafted suffix tokens are re-verified exactly).

(import (only-in :gerbil/runtime/c3 c4-linearize*)
        (only-in :clan/poo/object .def .o .@ .call)
        :tao3k/kontinuum/std/contracts/objects
        "utf-bpe-normalizer.ss")

(export
  diamond-linearize-nodes
  diamond-count-node-visits
  (struct-out hot-suffix-record)
  (struct-out salvage-graft-plan)
  make-empty-hot-suffix
  capture-hot-suffix
  plan-hot-suffix-graft
  make-diamond-wave-context
  DiamondProposalBase.
  HotSuffixSalvageMixin.
  ExternalSkeletonMixin.
  MtpNeuralBranchMixin.
  EngramPriorMixin.
  BpeDualHypMixin.
  DiamondWaveComposer.)

;; -------------------------------------------------------------------------
;; 1. Native `:gerbil/runtime/c3` `c4-linearize*` Diamond Resolver
;; -------------------------------------------------------------------------

(def (diamond-linearize-nodes root get-parents (eq-fn eq?) (name-fn (lambda (x) x)))
  (let ((memo (make-hash-table-eq)))
    (let compute ((nd root))
      (or (hash-get memo nd)
          (let ((pl (call-with-values
                      (lambda ()
                        (c4-linearize*
                          (list nd)
                          (list (get-parents nd))
                          suffix: (lambda (_) #f)
                          get-precedence-list: compute
                          eq: eq-fn
                          get-name: name-fn))
                      (lambda (order . _) order))))
            (hash-put! memo nd pl)
            pl)))))

(def (diamond-count-node-visits order target (eq-fn eq?)) => :fixnum
  (let lp ((xs order) (n 0 :- :fixnum)) => :fixnum
    (cond ((null? xs) n)
          ((eq-fn (car xs) target) (lp (cdr xs) (fx+ n 1)))
          (else (lp (cdr xs) n)))))

;; -------------------------------------------------------------------------
;; 2. Hot Suffix Salvage & RoPE Offset Shift (Strict Zero-ULP Gate)
;; -------------------------------------------------------------------------

(defstruct hot-suffix-record
  ((tokens        : :list)
   (rejected-tok  : :fixnum)
   (target-tok    : :fixnum)
   (orig-base-pos : :fixnum)
   (old-span-len  : :fixnum)
   (new-span-len  : :fixnum)
   (cosine-sim    : :flonum)
   (wave-epoch    : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#hot-suffix-record)

(defstruct salvage-graft-plan
  ((tokens               : :list)
   (rope-delta-pos       : :fixnum)
   (shifted-positions    : :list)
   (reuse-shifted-state? : :boolean)
   (draft-steps-saved    : :fixnum)
   (utf-valid?           : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#salvage-graft-plan)

(def (make-empty-hot-suffix (epoch : :fixnum := 0)) => hot-suffix-record
  (make-hot-suffix-record '() -1 -1 0 1 1 0.0 epoch))

(def (capture-hot-suffix (draft-tokens : :list)
                         (reject-idx : :fixnum)
                         (target-tok : :fixnum)
                         (spine-pos-before : :fixnum)
                         (wave-epoch : :fixnum := 0)
                         (old-span-len : :fixnum := 1)
                         (new-span-len : :fixnum := 1)
                         (cosine-sim : :real := 0.0))
  => hot-suffix-record
  (let ((n (length draft-tokens)))
    (if (or (fx< reject-idx 0) (fx>= (fx+ reject-idx 1) n))
      (make-empty-hot-suffix wave-epoch)
      (let* ((rej  (list-ref draft-tokens reject-idx))
             (tail (list-tail draft-tokens (fx+ reject-idx 1))))
        (make-hot-suffix-record
          tail rej target-tok
          (fx+ spine-pos-before reject-idx 1)
          (fxmax 1 old-span-len)
          (fxmax 1 new-span-len)
          (exact->inexact cosine-sim)
          wave-epoch)))))

;; Plan RoPE-shifted token-level grafting behind `anchor-pos`.
;; STRICT FAIL-CLOSED GATE: when `strict-zero-ulp?` is `#t`, `reuse-shifted-state?`
;; is UNCONDITIONALLY `#f` (grafted tokens are re-verified exactly in the next wave).
(def (plan-hot-suffix-graft (rec : hot-suffix-record)
                            (anchor-pos : :fixnum)
                            (max-seq : :fixnum)
                            (max-graft : :fixnum := 8)
                            (strict-zero-ulp? : :boolean := #t)
                            (allow-approx-state? : :boolean := #f)
                            (cosine-thresh : :real := 0.95)
                            (phase-tbl #f)
                            (init-debt : :fixnum := 0))
  => salvage-graft-plan
  (let* ((room  (fxmax 0 (fxmin max-graft (fx- max-seq anchor-pos))))
         (delta (fx- (hot-suffix-record-new-span-len rec)
                     (hot-suffix-record-old-span-len rec)))
         (raw   (hot-suffix-record-tokens rec)))
    (let lp ((xs raw) (debt init-debt) (k 0) (acc '()) (pos-acc '()) (ok? #t))
      (if (or (null? xs) (fx>= k room))
        (let* ((toks (reverse acc))
               (poss (reverse pos-acc))
               (len  (length toks))
               (state-ok? (and (not strict-zero-ulp?)
                               allow-approx-state?
                               (fx> len 0)
                               (fl>= (hot-suffix-record-cosine-sim rec)
                                     (exact->inexact cosine-thresh)))))
          (make-salvage-graft-plan toks delta poss state-ok? len ok?))
        (let* ((tk (car xs))
               (nd (if phase-tbl
                     (and (fixnum? tk) (fx>= tk 0) (fx< tk (u8vector-length phase-tbl))
                          (utf8-phase-step debt (u8vector-ref phase-tbl tk)))
                     0)))
          (if (not nd)
            (lp '() debt k acc pos-acc #f)
            (lp (cdr xs) nd (fx+ k 1)
                (cons tk acc)
                (cons (fx+ anchor-pos k) pos-acc)
                ok?)))))))

;; -------------------------------------------------------------------------
;; 3. Genuine POO Diamond Prototype Hierarchy (100% Token-ID Only)
;; -------------------------------------------------------------------------

(def (make-diamond-wave-context
       backend-id:             (p-backend-id "metal")
       wave-budget:            (p-wave-budget 8)
       anchor-pos:             (p-anchor-pos 0)
       max-seq:                (p-max-seq 2048)
       strict-zero-ulp?:       (p-strict-zero-ulp? #t)
       allow-approx-state?:    (p-allow-approx-state? #f)
       cosine-thresh:          (p-cosine-thresh 0.95)
       hot-suffix:             (p-hot-suffix #f)
       forced-skeleton-tokens: (p-forced-skeleton-tokens '())
       hot-vocab-tokens:       (p-hot-vocab-tokens '())
       neural-tokens:          (p-neural-tokens '())
       engram-tokens:          (p-engram-tokens '())
       bpe-fork-tokens:        (p-bpe-fork-tokens '())
       phase-tbl:              (p-phase-tbl #f)
       init-debt:              (p-init-debt 0))
  (.o backend-id:             p-backend-id
      wave-budget:            p-wave-budget
      anchor-pos:             p-anchor-pos
      max-seq:                p-max-seq
      strict-zero-ulp?:       p-strict-zero-ulp?
      allow-approx-state?:    p-allow-approx-state?
      cosine-thresh:          p-cosine-thresh
      hot-suffix:             p-hot-suffix
      forced-skeleton-tokens: p-forced-skeleton-tokens
      hot-vocab-tokens:       p-hot-vocab-tokens
      neural-tokens:          p-neural-tokens
      engram-tokens:          p-engram-tokens
      bpe-fork-tokens:        p-bpe-fork-tokens
      phase-tbl:              p-phase-tbl
      init-debt:              p-init-debt))

(def (%dedup-take-list xs limit)
  (let ((seen (make-hash-table-eq)))
    (let lp ((rest xs) (n 0) (acc '()))
      (if (or (null? rest) (fx>= n limit))
        (reverse acc)
        (let ((t (car rest)))
          (if (and (fixnum? t) (fx>= t 0) (not (hash-key? seen t)))
            (begin (hash-put! seen t #t) (lp (cdr rest) (fx+ n 1) (cons t acc)))
            (lp (cdr rest) n acc)))))))

(.def (DiamondProposalBase. self [AlgorithmEngineBase.])
  feature-name: 'diamond-suffix-salvage
  implementation-name: 'native-c4-diamond-hot-suffix-salvage-composer
  zero-ulp-exact?: #t
  mixin-name: 'diamond-base
  .collect-proposals: (lambda (_ctx) '())
  .draft-steps-saved: (lambda (_ctx) 0))

(.def (HotSuffixSalvageMixin. @ [DiamondProposalBase.])
  mixin-name: 'hot-suffix-salvage
  .salvage-plan:
   (lambda (ctx)
     (let ((hs (.@ ctx hot-suffix)))
       (if (hot-suffix-record? hs)
         (plan-hot-suffix-graft
           hs
           (.@ ctx anchor-pos)
           (.@ ctx max-seq)
           (.@ ctx wave-budget)
           (.@ ctx strict-zero-ulp?)
           (.@ ctx allow-approx-state?)
           (.@ ctx cosine-thresh)
           (.@ ctx phase-tbl)
           (.@ ctx init-debt))
         (make-salvage-graft-plan '() 0 '() #f 0 #t))))
  .salvage-tokens:
   (lambda (ctx)
     (salvage-graft-plan-tokens (.call HotSuffixSalvageMixin. .salvage-plan ctx))))

(.def (ExternalSkeletonMixin. @ [DiamondProposalBase.])
  mixin-name: 'external-skeleton
  .forced-skeleton-tokens: (lambda (ctx) (.@ ctx forced-skeleton-tokens))
  .hot-vocab-tokens:       (lambda (ctx) (.@ ctx hot-vocab-tokens)))

(.def (MtpNeuralBranchMixin. @ [DiamondProposalBase.])
  mixin-name: 'mtp-neural
  .neural-tokens: (lambda (ctx) (.@ ctx neural-tokens)))

(.def (EngramPriorMixin. @ [DiamondProposalBase.])
  mixin-name: 'engram-prior
  .engram-tokens: (lambda (ctx) (.@ ctx engram-tokens)))

(.def (BpeDualHypMixin. @ [DiamondProposalBase.])
  mixin-name: 'bpe-dual-hyp
  .bpe-fork-tokens: (lambda (ctx) (.@ ctx bpe-fork-tokens)))

;; 5-way Diamond Reconvergence Engine (`Std.Algorithms` Engine #25):
;; inherits all 5 mixins over shared `DiamondProposalBase.` resolved strictly once.
;; Optional `on-shortlist-sync` callback `(lambda (hot-vocab wave-toks engram-toks) ...)`
;; keeps `Std.Algorithms` 100% decoupled from upward runtime planes.
(.def (DiamondWaveComposer. self
        [HotSuffixSalvageMixin.
         ExternalSkeletonMixin.
         MtpNeuralBranchMixin.
         EngramPriorMixin.
         BpeDualHypMixin.])
  feature-name: 'diamond-suffix-salvage
  implementation-name: 'native-c4-diamond-hot-suffix-salvage-composer
  zero-ulp-exact?: #t
  mixin-name: 'diamond-wave-composer

  .diamond-precedence-order:
   (lambda ()
     (let ((parents-of
             (lambda (nd)
               (cond
                 ((eq? nd DiamondWaveComposer.)
                  (list HotSuffixSalvageMixin.
                        ExternalSkeletonMixin.
                        MtpNeuralBranchMixin.
                        EngramPriorMixin.
                        BpeDualHypMixin.))
                 ((eq? nd DiamondProposalBase.) '())
                 (else (list DiamondProposalBase.))))))
       (diamond-linearize-nodes DiamondWaveComposer. parents-of)))

  .compose-wave:
   (lambda (ctx (on-shortlist-sync #f))
     (let* ((budget   (fxmax 1 (.@ ctx wave-budget)))
            (splan    (.call self .salvage-plan ctx))
            (stoks    (salvage-graft-plan-tokens splan))
            (ftoks    (.call self .forced-skeleton-tokens ctx))
            (htoks    (.call self .hot-vocab-tokens ctx))
            (ntoks    (.call self .neural-tokens ctx))
            (etoks    (.call self .engram-tokens ctx))
            (btoks    (.call self .bpe-fork-tokens ctx))
            (order    (.call self .diamond-precedence-order))
            (root-cnt (diamond-count-node-visits order DiamondProposalBase.))
            (ordered-raw
              (apply append
                (map (lambda (nd)
                       (cond
                         ((eq? nd HotSuffixSalvageMixin.) stoks)
                         ((eq? nd ExternalSkeletonMixin.) ftoks)
                         ((eq? nd MtpNeuralBranchMixin.) ntoks)
                         ((eq? nd EngramPriorMixin.) etoks)
                         ((eq? nd BpeDualHypMixin.) btoks)
                         (else '())))
                     order)))
            (wave-toks (%dedup-take-list ordered-raw budget))
            (saved     (fxmin (length wave-toks)
                              (fx+ (length stoks) (length ftoks)))))
       (when (procedure? on-shortlist-sync)
         (on-shortlist-sync htoks wave-toks etoks))
       (.o backend-id:             (.@ ctx backend-id)
           wave-tokens:            wave-toks
           wave-len:               (length wave-toks)
           salvage-plan:           splan
           forced-skeleton-tokens: ftoks
           hot-vocab-tokens:       htoks
           draft-steps-saved:      saved
           reuse-shifted-state?:   (salvage-graft-plan-reuse-shifted-state? splan)
           diamond-root-visits:    root-cnt
           diamond-order-names:    (map (lambda (nd) (.@ nd mixin-name)) order)))))
