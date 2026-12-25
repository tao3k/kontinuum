;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Six-Law Epistemic Attention Routing Policy
;;; (`runtime/epistemic-attention/six-law-routing.ss`, RFC-0006 & ADR-0246).
;;;
;;; Formal Proofs: `SixLawPrefillOoppAttentionSafety.lean` (Theorems SL-1, SL-2b,
;;; SL-5, SL-6, SL-8, SL-9 & `[RED-NEG-SL-4..5]`) +
;;; `ics_six_law_prefill_oopp_attention_spec.qnt`.
;;;
;;; Replaces fixed-window block ceilings and byte-rate heuristics with:
;;;   - Law 1 (`BPAT`): exact KV bytes per accepted token (`effective-kv-bpat-bytes`)
;;;   - Law 3 (Honest Track Separation): `flat-strict-zero-ulp` fail-closed exact
;;;     (`strict-zero-ulp-flag? = #t`, `head-role-split? = #f`, `routed-admitted? = #f`)
;;;     vs opt-in `star-causal-routed-top-m`
;;;   - Law 4 (Maxwell's Demon Observer Cost Guard): `observer-bytes < saved-kv-bytes`
;;;   - Law 5 (Scale-Free Active Residency): zero hardcoded flat-window ceiling.
;;;
;;; Strictly pure Gerbil-POO: ZERO C/FFI, ZERO raw mutexes, ZERO mutable globals.

(import :clan/poo/object
        (only-in :clan/poo/type Type. Record Exactly Bool Symbol define-type element?)
        "./objects.ss"
        "./information-certificate.ss")

(export
  +six-law-track-flat-strict-zero-ulp+
  +six-law-track-star-causal-routed-top-m+
  (struct-out six-law-attention-dispatch-plan)
  SixLawAttentionDispatchPlanType
  SixLawRoutingContract
  SixLawAttentionPolicy.
  six-law-routing-sealed?
  six-law-strict-track?
  six-law-head-role-split-allowed?
  six-law-strict-zero-ulp-flag?
  six-law-all-blocks-in-bounds?
  six-law-routed-blocklist-admit?
  six-law-layer-kv-bpat-bytes
  six-law-plan-attention-dispatch)

(declare (block) (standard-bindings) (extended-bindings))

(def +six-law-track-flat-strict-zero-ulp+    'flat-strict-zero-ulp)
(def +six-law-track-star-causal-routed-top-m+ 'star-causal-routed-top-m)

(defstruct six-law-attention-dispatch-plan
  ((routing-track          : :symbol)
   (swa-window             : :fixnum)
   (n-q-heads              : :fixnum)
   (n-kv-heads             : :fixnum)
   (n-blocks               : :fixnum)
   (kept-blocks            : :list)
   (kept-count             : :fixnum)
   (routed-admitted?       : :boolean)
   (head-role-split?       : :boolean)
   (strict-zero-ulp-flag?  : :boolean)
   (full-kv-bytes          : :fixnum)
   (effective-bpat-bytes   : :fixnum)
   (observer-bytes         : :fixnum)
   (saved-kv-bytes         : :fixnum)
   (bpat-reduction-ratio   : :flonum)
   (reason                 : :symbol))
  id: tao3k/kontinuum#six-law-attention-dispatch-plan
  transparent: #t
  final: #t)

(define-type (SixLawAttentionDispatchPlanType @ Type.)
  .element?: six-law-attention-dispatch-plan?)

(def (six-law-strict-track? cert-or-track) => :boolean
  (let ((c (coerce-information-certificate cert-or-track)))
    (if (.@ c exact-zero-ulp?) #t #f)))

(def (six-law-head-role-split-allowed? cert-or-track) => :boolean
  (cert-admit-lossy-blocklist? cert-or-track))

(def (six-law-strict-zero-ulp-flag? cert-or-track) => :boolean
  (six-law-strict-track? cert-or-track))

;; Single-pass allocation-free bounds check and length counter; returns `-1` if invalid.
(def (%kept-blocks-checked-len (n-blocks : :fixnum) kept-blocks) => :fixnum
  (if (or (fx<= n-blocks 0) (not (list? kept-blocks)))
    -1
    (let lp ((xs kept-blocks) (cnt 0))
      (cond
        ((null? xs) cnt)
        ((not (pair? xs)) -1)
        ((let ((b (car xs)))
           (and (fixnum? b) (fx>= b 0) (fx< b n-blocks) (fx< cnt n-blocks)))
         (lp (cdr xs) (fx+ cnt 1)))
        (else -1)))))

(def (six-law-all-blocks-in-bounds? (n-blocks : :fixnum) (kept-blocks : :list)) => :boolean
  (if (and (fx>= n-blocks 0)
           (let lp ((xs kept-blocks))
             (cond
               ((null? xs) #t)
               ((and (fixnum? (car xs)) (fx>= (car xs) 0) (fx< (car xs) n-blocks))
                (lp (cdr xs)))
               (else #f))))
    #t #f))

;; Formal Theorem SL-6 & `[RED-NEG-SL-4..5]`:
;; Routed Super32 Metal 3 blocklist (`S_1`) admission predicate.
;; Strictly fail-closed on:
;;   - `flat-strict-zero-ulp` (or any unrecognized track)
;;   - SWA layers (`swa-window > 0`)
;;   - non-B=1 or speculative tree waves (`batch != 1` or `is-tree != 0`)
;;   - stale KV write or compaction epochs
;;   - empty, oversized, or out-of-bounds `kept-blocks`
;;   - negative-ROI Maxwell observer cost (`observer-bytes >= saved-kv-bytes`).
(def (six-law-routed-blocklist-admit?
       routing-track
       (swa-window : :fixnum)
       (batch : :fixnum)
       (is-tree : :fixnum)
       (emuu-kv-write-epoch : :fixnum)
       (route-epoch : :fixnum)
       (emuu-kv-compaction-epoch : :fixnum)
       (route-compaction-epoch : :fixnum)
       (n-blocks : :fixnum)
       (kept-blocks : :list)
       (kv-bytes-per-block : :fixnum)
       (observer-bytes : :fixnum)) => :boolean
  (if (and (cert-admit-lossy-blocklist? routing-track)
           (fx= swa-window 0)
           (fx= batch 1)
           (fx= is-tree 0)
           (fx= emuu-kv-write-epoch route-epoch)
           (fx= emuu-kv-compaction-epoch route-compaction-epoch)
           (fx> kv-bytes-per-block 0)
           (fx>= observer-bytes 0)
           (let ((klen (%kept-blocks-checked-len n-blocks kept-blocks)))
             (and (fx> klen 0)
                  (fx<= klen n-blocks)
                  (let ((saved (* (fx- n-blocks klen) kv-bytes-per-block)))
                    (< observer-bytes saved)))))
    #t #f))

(def (six-law-layer-kv-bpat-bytes
       (routed-admitted? : :boolean)
       (n-blocks : :fixnum)
       (kept-count : :fixnum)
       (kv-bytes-per-block : :fixnum)
       (observer-bytes : :fixnum)) => :fixnum
  (if routed-admitted?
    (+ (* kept-count (fxmax 0 kv-bytes-per-block)) (fxmax 0 observer-bytes))
    (* (fxmax 0 n-blocks) (fxmax 0 kv-bytes-per-block))))

(.def (SixLawAttentionPolicy. @ AnchorFirstSuperWarpAttention.)
  kind: 'six-law-thermodynamic-super32-attn
  default-certificate: ZeroUlpExactCert.
  default-track: +six-law-track-flat-strict-zero-ulp+
  scale-free-corpus?: #t
  .strict-track?: six-law-strict-track?
  .head-role-split-allowed?: six-law-head-role-split-allowed?
  .strict-zero-ulp-flag?: six-law-strict-zero-ulp-flag?
  .admit-certified-super32?: cert-admit-anchor-first-super32?
  .effective-super32-cutoff: cert-effective-super32-cutoff
  .admit-routed-blocklist?:
    (lambda (track swa-win batch is-tree kv-ep rt-ep kv-cep rt-cep
                   n-blocks kept-blocks kv-bpb obs-bytes)
      (six-law-routed-blocklist-admit?
        track swa-win batch is-tree kv-ep rt-ep kv-cep rt-cep
        n-blocks kept-blocks kv-bpb obs-bytes))
  .plan-dispatch:
    (lambda (track n-q n-kv swa-win batch is-tree kv-ep rt-ep kv-cep rt-cep
                   n-blocks kept-blocks kv-bpb obs-bytes)
      (let* ((chk-len (%kept-blocks-checked-len n-blocks kept-blocks))
             (klen    (if (fx>= chk-len 0) chk-len 0))
             (full-b  (* (fxmax 0 n-blocks) (fxmax 0 kv-bpb)))
             (saved-b (if (and (fx> chk-len 0) (fx<= chk-len n-blocks) (fx> kv-bpb 0))
                        (* (fx- n-blocks chk-len) kv-bpb)
                        0))
             (strict? (six-law-strict-track? track))
             (admit?  (if (and (not strict?)
                               (cert-admit-lossy-blocklist? track)
                               (fx= swa-win 0)
                               (fx= batch 1)
                               (fx= is-tree 0)
                               (fx= kv-ep rt-ep)
                               (fx= kv-cep rt-cep)
                               (fx> kv-bpb 0)
                               (fx>= obs-bytes 0)
                               (fx> chk-len 0)
                               (< obs-bytes saved-b))
                        #t #f))
             (reason  (cond
                        (admit? 'routed-super32-admitted)
                        (strict? 'flat-strict-zero-ulp-locked)
                        ((not (fx= swa-win 0)) 'swa-layer-excluded)
                        ((or (not (fx= batch 1)) (not (fx= is-tree 0))) 'non-b1-or-tree-fallback)
                        ((or (not (fx= kv-ep rt-ep)) (not (fx= kv-cep rt-cep))) 'stale-route-epoch)
                        ((fx<= chk-len 0) 'invalid-or-oob-blocklist)
                        (else 'maxwell-observer-cost-exceeds-savings)))
             (eff-b   (six-law-layer-kv-bpat-bytes admit? n-blocks klen kv-bpb obs-bytes))
             (ratio   (if (fx> eff-b 0)
                        (fl/ (exact->inexact full-b) (exact->inexact eff-b))
                        1.0)))
        (make-six-law-attention-dispatch-plan
          (if (symbol? track) track (.@ (coerce-information-certificate track) kind))
          swa-win n-q n-kv n-blocks
          (if admit? kept-blocks '())
          (if admit? klen n-blocks)
          admit?
          (and (not strict?) (fx= swa-win 0))
          strict?
          full-b eff-b (if admit? obs-bytes 0) (if admit? saved-b 0) ratio reason))))

(def (six-law-plan-attention-dispatch
       routing-track
       (n-q-heads : :fixnum)
       (n-kv-heads : :fixnum)
       (swa-window : :fixnum)
       (batch : :fixnum)
       (is-tree : :fixnum)
       (emuu-kv-write-epoch : :fixnum)
       (route-epoch : :fixnum)
       (emuu-kv-compaction-epoch : :fixnum)
       (route-compaction-epoch : :fixnum)
       (n-blocks : :fixnum)
       (kept-blocks : :list)
       (kv-bytes-per-block : :fixnum)
       (observer-bytes : :fixnum)) => six-law-attention-dispatch-plan
  (.call SixLawAttentionPolicy. .plan-dispatch
         routing-track n-q-heads n-kv-heads swa-window batch is-tree
         emuu-kv-write-epoch route-epoch emuu-kv-compaction-epoch route-compaction-epoch
         n-blocks kept-blocks kv-bytes-per-block observer-bytes))

(def SixLawRoutingContract
  (.cc (Record kind: [(Exactly 'six-law-thermodynamic-super32-attn)]
               default-track: [(Exactly 'flat-strict-zero-ulp)]
               scale-free-corpus?: [(Exactly #t)])
       identity: 'runtime/epistemic-attention/six-law-routing-contract
       sealed: #t))

(.def SixLawRoutingContract.
  kind: 'six-law-thermodynamic-super32-attn
  default-track: 'flat-strict-zero-ulp
  scale-free-corpus?: #t)

(def *six-law-routing-sealed*
  (begin
    (force-object SixLawRoutingContract)
    (force-object SixLawRoutingContract.)
    (force-object SixLawAttentionPolicy.)
    (if (and (object? SixLawAttentionPolicy.)
             (object? SixLawRoutingContract.)
             (element? SixLawRoutingContract SixLawRoutingContract.))
      #t #f)))

(def (six-law-routing-sealed?) => :boolean
  *six-law-routing-sealed*)
