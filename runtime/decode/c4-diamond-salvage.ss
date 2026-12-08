;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Language-Blind POO C4 Diamond Reconvergence & Hot Suffix Salvage
;;; (`runtime/decode/c4-diamond-salvage.ss`, ADR-0158, REQ-C4-DM-1..5).
;;;
;;; STRICT ARCHITECTURAL BOUNDARY:
;;;   - 100% language-blind! Zero inline grammars, zero lexers, zero hardcoded
;;;     bracket/keyword rules inside the inference runtime. Any structured
;;;     language pack lives in `gerbil-parser/languages/<lang>/` (or dedicated
;;;     compiler packs like `compiler/abi/c/grammar.ss`) and passes opaque
;;;     integer vocabulary token IDs (`forced-skeleton-tokens`, `hot-vocab-tokens`).
;;;   - Diamond linearization delegates directly to Gerbil's native runtime
;;;     `:gerbil/runtime/c3` `c4-linearize*` and `clan/poo` multiple inheritance.
;;;   - UTF-8 cross-token byte phase verification reuses `std/algorithms/utf-bpe-normalizer.ss`
;;;     (backed by official `:std/encoding/utf8`).
;;;   - Hardware-agnostic across all 6 backends (`metal`, `cuda`, `rocm`,
;;;     `ascend`, `vulkan`, `cpu`).

(import (only-in :gerbil/runtime/c3 c4-linearize*)
        (only-in :clan/poo/object .def .o .@ .+ .call)
        :tao3k/kontinuum/std/algorithms/utf-bpe-normalizer
        :tao3k/kontinuum/runtime/emmu-kv/shortlist)

(export
  ;; Native C4 diamond linearization helper over `:gerbil/runtime/c3`
  c4-linearize-diamond-nodes
  c4-count-node-visits
  ;; Hot suffix salvage & RoPE shift (strict 0-ULP vs opt-in approx KV gate)
  (struct-out hot-suffix-record)
  (struct-out salvage-graft-plan)
  make-empty-hot-suffix
  capture-hot-suffix
  plan-hot-suffix-graft
  ;; Genuine POO C4 Diamond Prototype Hierarchy (`@ [A. B. ...]` -> native C4!)
  DiamondProposalBase.
  HotSuffixSalvageMixin.
  ExternalSkeletonMixin.
  MtpNeuralBranchMixin.
  EngramPriorMixin.
  BpeDualHypMixin.
  UnifiedC4WaveComposer.
  make-c4-wave-context)

;; -------------------------------------------------------------------------
;; 1. Native `:gerbil/runtime/c3` `c4-linearize*` Diamond Resolver
;;    (ZERO custom C4 implementation!)
;; -------------------------------------------------------------------------

(def (c4-linearize-diamond-nodes root get-parents (eq-fn eq?) (name-fn (lambda (x) x)))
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

(def (c4-count-node-visits order target (eq-fn eq?))
  (let lp ((xs order) (n 0))
    (cond ((null? xs) n)
          ((eq-fn (car xs) target) (lp (cdr xs) (fx+ n 1)))
          (else (lp (cdr xs) n)))))

;; -------------------------------------------------------------------------
;; 2. Hot Suffix Salvage & RoPE Offset Shift (Lean Theorems 24-30)
;; -------------------------------------------------------------------------

;; Retained suffix tokens `[d_{k+1} .. d_W]` captured when Wave `t` truncates at `k`.
(defstruct hot-suffix-record
  (tokens          ;; (listof fixnum) retained tail [d_{k+1}..d_W]
   rejected-tok    ;; fixnum d_k (the mismatched draft token)
   target-tok      ;; fixnum t*_k (the target correction token)
   orig-base-pos   ;; fixnum original spine pos of d_{k+1}
   old-span-len    ;; fixnum token count replaced (typically 1)
   new-span-len    ;; fixnum token count inserted (e.g. 1 or 2 under BPE split)
   cosine-sim      ;; flonum optional hidden-state cosine in [-1, 1] (0.0 if unknown)
   wave-epoch)     ;; fixnum lineage epoch when captured
  transparent: #t
  final: #t
  id: tao3k/kontinuum#hot-suffix-record)

(defstruct salvage-graft-plan
  (tokens             ;; (listof fixnum) UTF-8-valid grafted candidate tokens
   rope-delta-pos     ;; fixnum Δp = new-span-len - old-span-len
   shifted-positions  ;; (listof fixnum) exact anchor+i positions < max-seq
   reuse-shifted-kv?  ;; boolean — ALWAYS #f when strict-zero-ulp? is #t!
   draft-steps-saved  ;; fixnum == (length tokens)
   utf8-valid?)       ;; boolean
  transparent: #t
  final: #t
  id: tao3k/kontinuum#salvage-graft-plan)

(def (make-empty-hot-suffix (epoch : :fixnum := 0))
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
      (let* ((rej (list-ref draft-tokens reject-idx))
             (tail (list-tail draft-tokens (fx+ reject-idx 1))))
        (make-hot-suffix-record
          tail rej target-tok
          (fx+ spine-pos-before reject-idx 1)
          (fxmax 1 old-span-len)
          (fxmax 1 new-span-len)
          (exact->inexact cosine-sim)
          wave-epoch)))))

;; Plan RoPE-shifted token-level grafting behind `anchor-pos` (Lean Thms 24-28).
;; STRICT FAIL-CLOSED GATE: when `strict-zero-ulp?` is `#t`, `reuse-shifted-kv?`
;; is UNCONDITIONALLY `#f` (grafted tokens are re-verified exactly in Wave t+1!).
(def (plan-hot-suffix-graft (rec : hot-suffix-record)
                            (anchor-pos : :fixnum)
                            (max-seq : :fixnum)
                            (max-graft : :fixnum := 8)
                            (strict-zero-ulp? : :boolean := #t)
                            (allow-approx-kv? : :boolean := #f)
                            (cosine-thresh : :real := 0.95)
                            (phase-tbl #f)
                            (init-debt : :fixnum := 0))
  => salvage-graft-plan
  (let* ((room (fxmax 0 (fxmin max-graft (fx- max-seq anchor-pos))))
         (delta (fx- (hot-suffix-record-new-span-len rec)
                     (hot-suffix-record-old-span-len rec)))
         (raw (hot-suffix-record-tokens rec)))
    (let lp ((xs raw) (debt init-debt) (k 0) (acc '()) (pos-acc '()) (ok? #t))
      (if (or (null? xs) (fx>= k room))
        (let* ((toks (reverse acc))
               (poss (reverse pos-acc))
               (len  (length toks))
               (kv-ok? (and (not strict-zero-ulp?)
                            allow-approx-kv?
                            (fx> len 0)
                            (>= (hot-suffix-record-cosine-sim rec)
                                (exact->inexact cosine-thresh)))))
          (make-salvage-graft-plan toks delta poss kv-ok? len ok?))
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
;; 3. Genuine POO C4 Diamond Prototype Hierarchy (100% Token-ID Only!)
;;    Every mixin inherits the single shared `DiamondProposalBase.` root.
;;    Native `:gerbil/runtime/c3` `c4-linearize*` visits it strictly ONCE!
;; -------------------------------------------------------------------------

(def (make-c4-wave-context
       backend-id:             (p-backend-id "metal")
       wave-budget:            (p-wave-budget 8)
       anchor-pos:             (p-anchor-pos 0)
       max-seq:                (p-max-seq 2048)
       strict-zero-ulp?:       (p-strict-zero-ulp? #t)
       allow-approx-kv?:       (p-allow-approx-kv? #f)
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
      allow-approx-kv?:       p-allow-approx-kv?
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

;; Single shared diamond ancestor:
(.def (DiamondProposalBase. self)
  mixin-name: 'diamond-base
  .collect-proposals: (lambda (_ctx) '())
  .draft-steps-saved: (lambda (_ctx) 0))

;; Branch 1: Hot Suffix Salvage + RoPE shift (strict token graft by default!)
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
           (.@ ctx allow-approx-kv?)
           (.@ ctx cosine-thresh)
           (.@ ctx phase-tbl)
           (.@ ctx init-debt))
         (make-salvage-graft-plan '() 0 '() #f 0 #t))))
  .salvage-tokens:
   (lambda (ctx)
     (salvage-graft-plan-tokens (.call HotSuffixSalvageMixin. .salvage-plan ctx))))

;; Branch 2: External Caller-Supplied Token-ID Hints (language-blind! Produced by
;; external `gerbil-parser/languages/<lang>/` packs or schema decoders; default '()).
(.def (ExternalSkeletonMixin. @ [DiamondProposalBase.])
  mixin-name: 'external-skeleton
  .forced-skeleton-tokens: (lambda (ctx) (.@ ctx forced-skeleton-tokens))
  .hot-vocab-tokens:       (lambda (ctx) (.@ ctx hot-vocab-tokens)))

;; Branch 3: Neural MTP / Cross-Tokenizer Drafter
(.def (MtpNeuralBranchMixin. @ [DiamondProposalBase.])
  mixin-name: 'mtp-neural
  .neural-tokens: (lambda (ctx) (.@ ctx neural-tokens)))

;; Branch 4: Cold-Start Engram N-gram Prior
(.def (EngramPriorMixin. @ [DiamondProposalBase.])
  mixin-name: 'engram-prior
  .engram-tokens: (lambda (ctx) (.@ ctx engram-tokens)))

;; Branch 5: Dual-Hypothesis Byte-Identical BPE Fork
(.def (BpeDualHypMixin. @ [DiamondProposalBase.])
  mixin-name: 'bpe-dual-hyp
  .bpe-fork-tokens: (lambda (ctx) (.@ ctx bpe-fork-tokens)))

;; True 5-way C4 Diamond Reconvergence Prototype: inherits ALL 5 mixins over
;; shared `DiamondProposalBase.` resolved strictly ONCE by `c4-linearize*`!
(.def (UnifiedC4WaveComposer. self
        [HotSuffixSalvageMixin.
         ExternalSkeletonMixin.
         MtpNeuralBranchMixin.
         EngramPriorMixin.
         BpeDualHypMixin.])
  mixin-name: 'unified-c4-wave-composer

  .c4-precedence-order:
   (lambda ()
     (let ((parents-of
             (lambda (nd)
               (cond
                 ((eq? nd UnifiedC4WaveComposer.)
                  (list HotSuffixSalvageMixin.
                        ExternalSkeletonMixin.
                        MtpNeuralBranchMixin.
                        EngramPriorMixin.
                        BpeDualHypMixin.))
                 ((eq? nd DiamondProposalBase.) '())
                 (else (list DiamondProposalBase.))))))
       (c4-linearize-diamond-nodes UnifiedC4WaveComposer. parents-of)))

  .compose-wave:
   (lambda (ctx (shortlist-st #f))
     (let* ((budget   (fxmax 1 (.@ ctx wave-budget)))
            (splan    (.call self .salvage-plan ctx))
            (stoks    (salvage-graft-plan-tokens splan))
            (ftoks    (.call self .forced-skeleton-tokens ctx))
            (htoks    (.call self .hot-vocab-tokens ctx))
            (ntoks    (.call self .neural-tokens ctx))
            (etoks    (.call self .engram-tokens ctx))
            (btoks    (.call self .bpe-fork-tokens ctx))
            (order    (.call self .c4-precedence-order))
            (root-cnt (c4-count-node-visits order DiamondProposalBase.))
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
       (when (emmu-kv-shortlist-state? shortlist-st)
         (when (pair? htoks)
           (emmu-shortlist-record-ast-tokens! shortlist-st htoks))
         (emmu-shortlist-compose! shortlist-st wave-toks etoks))
       (.o backend-id:             (.@ ctx backend-id)
           wave-tokens:            wave-toks
           wave-len:               (length wave-toks)
           salvage-plan:           splan
           forced-skeleton-tokens: ftoks
           hot-vocab-tokens:       htoks
           draft-steps-saved:      saved
           reuse-shifted-kv?:      (salvage-graft-plan-reuse-shifted-kv? splan)
           c4-root-visits:         root-cnt
           c4-order-names:         (map (lambda (nd) (.@ nd mixin-name)) order)))))
