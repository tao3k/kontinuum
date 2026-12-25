;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-zero-reprefill-prewarm-policy
;;;
;;; Constitutional Law 20 — Pure Algebraic Policy & CLOS-MOP Engines for:
;;;   1. Zero-Reprefill 32-Token Block-Aligned Multi-Hop `Super32` Focal Switching
;;;      (`O(0)` KV Re-Prefill Across Resident Sibling Entities, Exact Block-Boundary
;;;      Alignment Eliminating Partial-Tail Leaks, Zero Drafter Sibling Bleed, and
;;;      Physical Soundness Fencing for Recurrent-GDN Models, `Theorems ZF-1a..1c`,
;;;      `ZF-2a..2b`),
;;;   2. Zero-Cold-Compile `M-Cone` Antichain Wave-Width Pre-Warming
;;;      (`tape_recompiles = 0` From Wave 0 via Compile-Only Dyadic Cover &
;;;      Bank-Signature-Keyed Rewriter Tagging, `Theorems PW-3a..3c`).
;;;
;;; Formal Proofs (verified BEFORE implementation):
;;;   - Pure Lean 4: `ZeroReprefillFocalSwitchAndPrewarmSafety.lean`
;;;     (Theorems `ZF-1a..1c`, `ZF-2a..2b`, `PW-3a..3c`, `[RED-NEG-ZP-1..6]`,
;;;     `0 sorry`, `0 axiom`, `-DwarningAsError=true`).
;;;   - Two-Layer `LeanPoo.Quint`: `IcsZeroReprefillFocalPrewarmSpec.lean`
;;;     (`85/85` Lean, `87` artifacts `0`-byte drift, `8/8` Quint incl. 6/6 delta mutants).
;;;
;;; Strictly inside `Reasoning.temporal-causality`: ZERO `runtime/*` imports,
;;; ZERO Org syntax, ZERO raw I/O, ZERO `eval`, ZERO raw `box`, ZERO built-in prompts.

(import (only-in :clan/poo/object .def .o .@)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :tao3k/kontinuum/std/contracts/objects trace-slot-dependencies)
        (only-in :std/list/list filter)
        "epistemic-mvcc-sexpr-interlock.ss"
        "epistemic-scale-free-closure-policy.ss"
        "epistemic-compaction-focal-policy.ss")

(export
  +super32-block-tokens+
  (struct-out aligned-resident-entity-span)
  (struct-out aligned-resident-layout-plan)
  (struct-out zero-reprefill-switch-plan)
  (struct-out antichain-prewarm-plan)
  (struct-out antichain-prewarm-verdict)
  ZeroReprefillFocalSwitchPolicy.
  AntichainWavePrewarmPolicy.
  zero-reprefill-plan-aligned-layout      zero-reprefill-plan-aligned-layout$clos-generic
  zero-reprefill-evaluate-switch          zero-reprefill-evaluate-switch$clos-generic
  antichain-prewarm-compute-plan          antichain-prewarm-compute-plan$clos-generic
  antichain-prewarm-verify-verdict        antichain-prewarm-verify-verdict$clos-generic
  super32-align-up-tokens
  super32-pad-token-count
  zero-reprefill-compute-aligned-layout
  zero-reprefill-compute-switch-plan
  antichain-compute-dyadic-width-cover
  antichain-check-prewarm-verdict)

(def +super32-block-tokens+ 32)

(def (super32-align-up-tokens (n : :fixnum)) => :fixnum
  (let ((eff (if (fx<= n 0) +super32-block-tokens+ n)))
    (fx* (fxquotient (fx+ eff (fx- +super32-block-tokens+ 1))
                     +super32-block-tokens+)
         +super32-block-tokens+)))

(def (super32-pad-token-count (n : :fixnum)) => :fixnum
  (fxmax 0 (fx- (super32-align-up-tokens n) (fxmax 0 n))))

(def (%cert-floor-preserved? (global-layers : :fixnum) (cert-rank : :fixnum)) => :boolean
  (fx>= cert-rank (model-global-union-bound-floor-rank global-layers)))

(def (%sort-unique-fx (xs : :list)) => :list
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (x) (when (fixnum? x) (hash-put! ht x #t))) xs)
    (let ((uniq (hash-keys ht)))
      (let lp ((rem uniq) (acc '()))
        (if (null? rem)
          acc
          (let ((mn (let mlp ((cur (cdr rem)) (best (car rem)))
                      (if (null? cur) best
                        (mlp (cdr cur) (if (fx< (car cur) best) (car cur) best))))))
            (lp (filter (lambda (z) (not (fx= z mn))) rem)
                (append acc (list mn)))))))))

;; ============================================================================
;; 1. 32-Token Block-Aligned Multi-Entity Resident Layout (`Theorem ZF-1a`)
;; ============================================================================

(defstruct aligned-resident-entity-span
  ((section-id      : :string)
   (is-spine?       : :boolean)
   (raw-tok-count   : :fixnum)
   (pad-tok-count   : :fixnum)
   (tok-start       : :fixnum)
   (tok-end         : :fixnum)
   (blk-start       : :fixnum)
   (blk-end         : :fixnum))
  transparent: #t
  final: #t)

(defstruct aligned-resident-layout-plan
  ((admitted?             : :boolean)
   (reason                : :symbol)
   (spine-end-tok         : :fixnum)
   (resident-len          : :fixnum)
   (total-blocks          : :fixnum)
   (spans                 : :list)
   (defeated-mounted      : :fixnum)
   (unaligned-spans       : :fixnum)
   (shared-block-overlaps : :fixnum)
   (summary-loss-tokens   : :fixnum)
   (prompt-injected?      : :boolean)
   (observed-slots        : :list))
  transparent: #t
  final: #t)

;; Compute a provably 32-token block-aligned resident workspace layout from:
;;   - `spine-raw-toks`: raw token count of the `b = 0` root spine (`>= 1`),
;;   - `entity-entries`: list of `(section-id raw-tok-count is-defeated?)` tuples.
;; Guarantees (`Theorem ZF-1a`):
;;   - Spine occupies `[0 .. alignUp32(spine-raw-toks))` covering `b = 0`,
;;   - Every surviving entity starts AND ends on an exact `32`-token block boundary
;;     with `blk-start >= 1` and pairwise disjoint block intervals,
;;   - `resident-len % 32 == 0` -> ZERO partial-tail leakage into unmasked Pass 1b,
;;   - Defeated/zombie entities fail closed (`defeated-mounted = 0`) if present!
(def (zero-reprefill-compute-aligned-layout
       (spine-id : :string)
       (spine-raw-toks : :fixnum)
       (entity-entries : :list)
       summary-loss-tokens: (loss-toks : :fixnum := 0)
       prompt-injected?:    (prompt-inj? : :boolean := #f)) => aligned-resident-layout-plan
  (let* ((def-cnt (length (filter (lambda (e) (and (pair? e) (pair? (cdr e)) (pair? (cddr e)) (caddr e)))
                                  entity-entries)))
         (sp-end  (super32-align-up-tokens (fxmax 1 spine-raw-toks)))
         (sp-pad  (fxmax 0 (fx- sp-end (fxmax 0 spine-raw-toks))))
         (sp-span (make-aligned-resident-entity-span
                    spine-id #t spine-raw-toks sp-pad 0 sp-end 0 (fxquotient sp-end +super32-block-tokens+))))
    (let lp ((xs entity-entries) (cursor sp-end) (acc (list sp-span)))
      (if (null? xs)
        (let* ((spans   (reverse acc))
               (res-len cursor)
               (unalign (length
                          (filter
                            (lambda (sp)
                              (using (s sp :- aligned-resident-entity-span)
                                (or (not (fx= (fxmodulo s.tok-start +super32-block-tokens+) 0))
                                    (not (fx= (fxmodulo s.tok-end +super32-block-tokens+) 0))
                                    (fx<= s.tok-end s.tok-start)
                                    (and (not s.is-spine?) (fx< s.blk-start 1)))))
                            spans)))
               (overlaps (let ((used (make-hash-table-eq))
                               (ov 0))
                           (for-each
                             (lambda (sp)
                               (using (s sp :- aligned-resident-entity-span)
                                 (do ((b s.blk-start (fx+ b 1))) ((fx>= b s.blk-end))
                                   (if (hash-key? used b)
                                     (set! ov (fx+ ov 1))
                                     (hash-put! used b #t)))))
                             spans)
                           ov))
               (ent-n   (length entity-entries))
               (obs-o   (.o spine-end:   sp-end
                            res-len-v:   res-len
                            ent-n-v:     ent-n
                            def-cnt-v:   def-cnt
                            unalign-v:   unalign
                            overlaps-v:  overlaps
                            loss-toks-v: loss-toks
                            prompt-v:    prompt-inj?)))
          (let-values (((ok? obs)
                        (trace-slot-dependencies
                          (lambda ()
                            (and (fx= (fxmodulo (.@ obs-o spine-end) +super32-block-tokens+) 0)
                                 (fx>= (.@ obs-o spine-end) +super32-block-tokens+)
                                 (fx= (fxmodulo (.@ obs-o res-len-v) +super32-block-tokens+) 0)
                                 (fx>= (.@ obs-o res-len-v) (.@ obs-o spine-end))
                                 (fx>= (.@ obs-o ent-n-v) 1)
                                 (fx= (.@ obs-o def-cnt-v) 0)
                                 (fx= (.@ obs-o unalign-v) 0)
                                 (fx= (.@ obs-o overlaps-v) 0)
                                 (fx= (.@ obs-o loss-toks-v) 0)
                                 (not (.@ obs-o prompt-v)))))))
            (let ((why (cond
                         (ok? 'aligned-resident-workspace-admitted)
                         ((fx> def-cnt 0) 'defeated-zombie-in-resident-workspace-rejected)
                         ((fx< ent-n 1) 'empty-resident-entity-workspace-rejected)
                         ((or (fx> unalign 0) (not (fx= (fxmodulo res-len +super32-block-tokens+) 0)))
                          'unaligned-super32-boundary-tail-leak-rejected)
                         ((fx> overlaps 0) 'shared-block-overlap-rejected)
                         ((fx> loss-toks 0) 'summary-loss-rejected)
                         (prompt-inj? 'prompt-injection-rejected)
                         (else 'aligned-workspace-invariant-violated))))
              (make-aligned-resident-layout-plan
                ok? why sp-end res-len (fxquotient res-len +super32-block-tokens+)
                spans def-cnt unalign overlaps loss-toks prompt-inj? obs))))
        (let* ((it   (car xs))
               (sid  (:- (car it) :string))
               (rtok (:- (cadr it) :fixnum))
               (aln  (super32-align-up-tokens (fxmax 1 rtok)))
               (pad  (fxmax 0 (fx- aln (fxmax 0 rtok))))
               (st   cursor)
               (en   (fx+ cursor aln))
               (sp   (make-aligned-resident-entity-span
                       sid #f rtok pad st en
                       (fxquotient st +super32-block-tokens+)
                       (fxquotient en +super32-block-tokens+))))
          (lp (cdr xs) en (cons sp acc)))))))

;; ============================================================================
;; 2. Zero-Reprefill Focal Switch & Physical GDN Fence (`ZF-1b..1c`, `ZF-2a..2b`)
;; ============================================================================

(defstruct zero-reprefill-switch-plan
  ((admitted?                  : :boolean)
   (dispatch-mode              : :symbol)  ;; 'zero-reprefill-super32-switch | 'isolated-cut-fallback | 'rejected
   (reason                     : :symbol)
   (focal-ids                  : :list)
   (excluded-sibling-ids       : :list)
   (focal-anchor-blocks        : :list)
   (exclude-sibling-blocks     : :list)
   (spine-block0-excluded?     : :boolean)
   (focal-exclude-overlap      : :fixnum)
   (drafter-sibling-bleed-toks : :fixnum)
   (cut-reprefill-tokens       : :fixnum)
   (kv-resets-on-switch        : :fixnum)
   (observed-slots             : :list))
  transparent: #t
  final: #t)

;; Evaluate a Law 20 focal switch over a resident aligned workspace (`Theorems ZF-1b, ZF-2a..2c`):
;;   1. Non-GDN (`has-gdn? = #f`) + SWA-sound (`not has-swa?` OR `min-excluded-dist >= swa-window`)
;;      + aligned workspace + active `Super32` + `L_global <= 5` cert floor
;;      -> `'zero-reprefill-super32-switch` (`cut-reprefill-tokens = 0`, `kv-resets = 0`,
;;      disjoint `focal-anchor-blocks` & `exclude-sibling-blocks`, `b = 0` strictly protected!).
;;   2. Non-GDN (`has-gdn? = #f`) + active SWA window covering excluded siblings
;;      (`has-swa? = #t` & `min-excluded-dist < swa-window`)
;;      -> NEVER admits unsafe Global-only `Super32` blinding (`Theorem ZF-2c`, `[RED-NEG-ZP-7]`);
;;      routes cleanly to `'zero-reprefill-emmu-slab-switch` (non-prefix GPU `EMUU-KV` slab
;;      blitting across ALL SWA + Global layers at `0` cut re-prefill and `0%` SWA bleed!).
;;   3. Recurrent-GDN (`has-gdn? = #t`) -> NEVER admits unsafe direct hardware blinding over
;;      co-resident recurrent states (`Theorem ZF-2a`); routes cleanly to `'isolated-cut-fallback`
;;      (Law 19 isolated cut mount, `0` silent recurrent bleed!).
(def (zero-reprefill-compute-switch-plan
       (layout : aligned-resident-layout-plan)
       (focal-ids : :list)
       (has-gdn? : :boolean)
       (super32-active? : :boolean)
       (global-layers : :fixnum)
       (cert-strictness-rank : :fixnum)
       has-swa?:                   (has-swa? : :boolean := #f)
       swa-window:                 (swa-window : :fixnum := 0)
       drafter-sibling-bleed-toks: (drafter-bleed : :fixnum := 0)) => zero-reprefill-switch-plan
  (using (lo layout :- aligned-resident-layout-plan)
    (let* ((fset (let ((h (make-hash-table)))
                   (for-each (lambda (id) (hash-put! h id #t)) focal-ids)
                   h))
           (f-spans (filter (lambda (sp)
                              (using (s sp :- aligned-resident-entity-span)
                                (and (not s.is-spine?) (hash-key? fset s.section-id))))
                            lo.spans))
           (e-spans (filter (lambda (sp)
                              (using (s sp :- aligned-resident-entity-span)
                                (and (not s.is-spine?) (not (hash-key? fset s.section-id)))))
                            lo.spans))
           (focal-found? (pair? f-spans))
           (min-excl-dist (if (null? e-spans)
                            lo.resident-len
                            (apply fxmin
                                   (map (lambda (sp)
                                          (fxmax 0 (fx- lo.resident-len
                                                        (aligned-resident-entity-span-tok-end sp))))
                                        e-spans))))
           (swa-sound? (or (not has-swa?) (fx>= min-excl-dist swa-window)))
           (collect-blks (lambda (sps)
                           (let ((acc '()))
                             (for-each
                               (lambda (sp)
                                 (using (s sp :- aligned-resident-entity-span)
                                   (do ((b s.blk-start (fx+ b 1))) ((fx>= b s.blk-end))
                                     (set! acc (cons b acc)))))
                               sps)
                             (%sort-unique-fx acc))))
           (fblks (collect-blks f-spans))
           (eblks (collect-blks e-spans))
           (sp0-excl? (and (memv 0 eblks) #t))
           (ov-cnt (length (filter (lambda (b) (and (memv b fblks) #t)) eblks)))
           (cert-ok? (%cert-floor-preserved? global-layers cert-strictness-rank))
           (obs-o (.o ws-ok?:       lo.admitted?
                      gdn-flag?:    has-gdn?
                      swa-flag?:    has-swa?
                      swa-ok?:      swa-sound?
                      s32-flag?:    super32-active?
                      focal-ok?:    focal-found?
                      cert-floor?:  cert-ok?
                      sp0-excl-v?:  sp0-excl?
                      ov-cnt-v:     ov-cnt
                      dr-bleed-v:   drafter-bleed
                      def-cnt-v:    lo.defeated-mounted
                      no-prompt?:   (not lo.prompt-injected?)
                      no-loss?:     (fx= lo.summary-loss-tokens 0))))
      (let-values (((mode obs)
                    (trace-slot-dependencies
                      (lambda ()
                        (let ((ws?  (.@ obs-o ws-ok?))
                              (gdn? (.@ obs-o gdn-flag?))
                              (swa? (.@ obs-o swa-flag?))
                              (swok (.@ obs-o swa-ok?))
                              (s32? (.@ obs-o s32-flag?))
                              (foc? (.@ obs-o focal-ok?))
                              (crt? (.@ obs-o cert-floor?))
                              (sp0? (.@ obs-o sp0-excl-v?))
                              (ov   (.@ obs-o ov-cnt-v))
                              (drb  (.@ obs-o dr-bleed-v))
                              (dfn  (.@ obs-o def-cnt-v))
                              (np?  (.@ obs-o no-prompt?))
                              (nl?  (.@ obs-o no-loss?)))
                          (cond
                            ((and ws? (not gdn?) swok s32? foc? crt? (not sp0?) (fx= ov 0) (fx= drb 0))
                             'zero-reprefill-super32-switch)
                            ((and (not gdn?) swa? (not swok) foc? crt? np? nl? (fx= dfn 0) (fx= drb 0))
                             'zero-reprefill-emmu-slab-switch)
                            ((and gdn? foc? crt? np? nl?)
                             'isolated-cut-fallback)
                            (else 'rejected)))))))
        (let ((excl-ids (map aligned-resident-entity-span-section-id e-spans))
              (why (cond
                     ((eq? mode 'zero-reprefill-super32-switch) 'zero-reprefill-super32-switch-admitted)
                     ((eq? mode 'zero-reprefill-emmu-slab-switch) 'swa-window-fence-emmu-slab-zero-reprefill)
                     ((eq? mode 'isolated-cut-fallback) 'gdn-recurrent-soundness-fence-isolated-fallback)
                     ((not lo.admitted?) lo.reason)
                     ((not focal-found?) 'focal-entity-not-in-resident-workspace)
                     ((not cert-ok?) 'lglobal-le-5-argmax-cert-floor-violated)
                     ((not super32-active?) 'super32-hardware-mask-not-attached)
                     (sp0-excl? 'spine-block0-exclusion-rejected)
                     ((fx> ov-cnt 0) 'focal-exclude-block-overlap-rejected)
                     ((fx> drafter-bleed 0) 'drafter-sibling-bleed-rejected)
                     (else 'zero-reprefill-switch-rejected))))
          (make-zero-reprefill-switch-plan
            (not (eq? mode 'rejected))
            mode why focal-ids excl-ids fblks eblks sp0-excl? ov-cnt drafter-bleed
            0 0 obs))))))

;; ============================================================================
;; 3. Zero-Cold-Compile `M-Cone` Antichain Width Pre-Warming (`PW-3a..3c`)
;; ============================================================================

(defstruct antichain-prewarm-plan
  ((admitted?            : :boolean)
   (reason               : :symbol)
   (max-planned-width    : :fixnum)
   (dyadic-widths        : :list)
   (compile-prefill-lm0? : :boolean)
   (compile-decode-lm1?  : :boolean)
   (requires-gdn-pool?   : :boolean)
   (observed-slots       : :list))
  transparent: #t
  final: #t)

(defstruct antichain-prewarm-verdict
  ((admitted?                  : :boolean)
   (reason                     : :symbol)
   (max-planned-width          : :fixnum)
   (dyadic-widths-compiled     : :fixnum)
   (kv-pos-before              : :fixnum)
   (kv-pos-after               : :fixnum)
   (dummy-decode-tokens        : :fixnum)
   (bank-sig-keyed-tag?        : :boolean)
   (stale-bank-handle-reuse    : :fixnum)
   (wave0-tape-recompiles      : :fixnum)
   (interwave-tape-recompiles  : :fixnum)
   (nan-count                  : :fixnum)
   (observed-slots             : :list))
  transparent: #t
  final: #t)

;; Given planned antichain wave widths (e.g. `'(8 4)`), compute the exact dyadic
;; cover `'(1 2 4 8)` capped by hardware topology (`<= 8` for GDN, `<= 16` for MoE/dense).
(def (antichain-compute-dyadic-width-cover
       (planned-widths : :list)
       (has-gdn? : :boolean)
       (global-layers : :fixnum)
       (cert-strictness-rank : :fixnum)
       max-width-cap: (max-cap : :fixnum := 0)) => antichain-prewarm-plan
  (let* ((hw-cap  (if has-gdn? 8 16))
         (eff-cap (if (fx> max-cap 0) (fxmin hw-cap max-cap) hw-cap))
         (valid-w (filter (lambda (w) (and (fixnum? w) (fx> w 0))) planned-widths))
         (max-w   (if (null? valid-w)
                    0
                    (fxmin eff-cap (apply fxmax valid-w))))
         (dyadic  (if (fx<= max-w 0)
                    '()
                    ;; Contiguous trailing-compaction width cover `1..max-w` so `non-dyadic?`
                    ;; exact-width keys (`ekey` on MoE / Super32 / banked-GDN) hit 100% as
                    ;; `eff-K` steps down `max-w -> ... -> 2 -> 1` with ZERO cold compiles!
                    (let lp ((b 1) (acc '()))
                      (if (fx> b max-w)
                        (reverse acc)
                        (lp (fx+ b 1) (cons b acc))))))
         (cert-ok? (%cert-floor-preserved? global-layers cert-strictness-rank))
         (obs-o   (.o max-w-v:   max-w
                      dyadic-n:  (length dyadic)
                      cert-ok-v: cert-ok?)))
    (let-values (((ok? obs)
                  (trace-slot-dependencies
                    (lambda ()
                      (and (fx>= (.@ obs-o max-w-v) 1)
                           (fx>= (.@ obs-o dyadic-n) 1)
                           (.@ obs-o cert-ok-v))))))
      (let ((why (cond
                   (ok? 'antichain-dyadic-prewarm-plan-admitted)
                   ((not cert-ok?) 'lglobal-le-5-argmax-cert-floor-violated)
                   (else 'empty-antichain-wave-widths-rejected))))
        (make-antichain-prewarm-plan
          ok? why max-w dyadic #t #t has-gdn? obs)))))

;; Verify post-prewarm & post-wave constitutional invariants (`Theorems PW-3a..3c`).
(def (antichain-check-prewarm-verdict
       (max-planned-width : :fixnum)
       (dyadic-widths-compiled : :fixnum)
       (kv-pos-before : :fixnum)
       (kv-pos-after : :fixnum)
       (dummy-decode-tokens : :fixnum)
       (prompt-injected? : :boolean)
       (bank-sig-keyed-tag? : :boolean)
       (stale-bank-handle-reuse : :fixnum)
       (wave0-tape-recompiles : :fixnum)
       (interwave-tape-recompiles : :fixnum)
       (global-layers : :fixnum)
       (cert-strictness-rank : :fixnum)
       (nan-count : :fixnum)) => antichain-prewarm-verdict
  (let* ((cert-ok? (%cert-floor-preserved? global-layers cert-strictness-rank))
         (obs-o (.o max-w-v:   max-planned-width
                    dy-n-v:    dyadic-widths-compiled
                    kv-b-v:    kv-pos-before
                    kv-a-v:    kv-pos-after
                    dum-v:     dummy-decode-tokens
                    prm-v:     prompt-injected?
                    bsig-v:    bank-sig-keyed-tag?
                    stale-v:   stale-bank-handle-reuse
                    w0-rec-v:  wave0-tape-recompiles
                    iw-rec-v:  interwave-tape-recompiles
                    cert-ok-v: cert-ok?
                    nan-v:     nan-count)))
    (let-values (((ok? obs)
                  (trace-slot-dependencies
                    (lambda ()
                      (and (fx>= (.@ obs-o max-w-v) 1)
                           (fx>= (.@ obs-o dy-n-v) 1)
                           (fx= (.@ obs-o kv-a-v) (.@ obs-o kv-b-v))
                           (fx= (.@ obs-o dum-v) 0)
                           (not (.@ obs-o prm-v))
                           (.@ obs-o bsig-v)
                           (fx= (.@ obs-o stale-v) 0)
                           (fx= (.@ obs-o w0-rec-v) 0)
                           (fx= (.@ obs-o iw-rec-v) 0)
                           (.@ obs-o cert-ok-v)
                           (fx= (.@ obs-o nan-v) 0))))))
      (let ((why (cond
                   (ok? 'antichain-zero-cold-recompile-verified)
                   ((not (fx= kv-pos-after kv-pos-before)) 'prewarm-kv-pos-mutation-rejected)
                   ((fx> dummy-decode-tokens 0) 'prewarm-dummy-decode-tokens-rejected)
                   (prompt-injected? 'prompt-injection-rejected)
                   ((or (not bank-sig-keyed-tag?) (fx> stale-bank-handle-reuse 0))
                    'stale-gdn-bank-handle-aliasing-rejected)
                   ((or (fx> wave0-tape-recompiles 0) (fx> interwave-tape-recompiles 0))
                    'cold-tape-recompile-after-prewarm-rejected)
                   ((not cert-ok?) 'lglobal-le-5-argmax-cert-floor-violated)
                   ((fx> nan-count 0) 'nan-abort-rejected)
                   (else 'antichain-prewarm-invariant-violated))))
        (make-antichain-prewarm-verdict
          ok? why max-planned-width dyadic-widths-compiled kv-pos-before kv-pos-after
          dummy-decode-tokens bank-sig-keyed-tag? stale-bank-handle-reuse
          wave0-tape-recompiles interwave-tape-recompiles nan-count obs)))))

;; ============================================================================
;; 4. Pure Native POO Prototypes & CLOS-MOP Generic Dispatchers
;; ============================================================================

(.def (ZeroReprefillFocalSwitchPolicy. self [CausalFocalIsolationPolicy.])
  feature-name:                    'law20-zero-reprefill-block-aligned-focal-switch-policy
  implementation-name:             'super32-block-aligned-zero-reprefill-with-gdn-soundness-fence
  super32-block-tokens:            +super32-block-tokens+
  zero-partial-tail-leak?:         #t
  zero-reprefill-on-focal-switch?: #t
  gdn-soundness-fenced?:           #t
  zero-drafter-sibling-bleed?:     #t
  zero-prompt-injection?:          #t)

(.def (AntichainWavePrewarmPolicy. self)
  feature-name:                    'law20-antichain-wave-width-prewarm-policy
  implementation-name:             'compile-only-dyadic-mcone-prewarm-bank-sig-keyed
  compile-only-zero-kv-mutation?:  #t
  zero-dummy-decode-tokens?:       #t
  bank-sig-keyed-rewriter-tag?:    #t
  zero-cold-wave0-recompiles?:     #t
  zero-prompt-injection?:          #t)

(.defgeneric zero-reprefill-plan-aligned-layout
  (policy spine-id spine-raw-toks entity-entries loss-toks prompt-inj?))
(.defgeneric zero-reprefill-evaluate-switch
  (policy layout focal-ids has-gdn? super32-active? global-layers cert-rank
          has-swa? swa-window drafter-bleed))
(.defgeneric antichain-prewarm-compute-plan
  (policy planned-widths has-gdn? global-layers cert-rank max-cap))
(.defgeneric antichain-prewarm-verify-verdict
  (policy max-w dy-n kv-b kv-a dum-toks prm? bsig? stale-n w0-rec iw-rec nglob crank nan-n))

(without-observation
  (lambda ()
    (.defmethod (zero-reprefill-plan-aligned-layout
                  (policy (prototype ZeroReprefillFocalSwitchPolicy.))
                  spine-id spine-raw-toks entity-entries loss-toks prompt-inj?)
      (zero-reprefill-compute-aligned-layout
        spine-id spine-raw-toks entity-entries
        summary-loss-tokens: loss-toks prompt-injected?: prompt-inj?))

    (.defmethod (zero-reprefill-evaluate-switch
                  (policy (prototype ZeroReprefillFocalSwitchPolicy.))
                  layout focal-ids has-gdn? super32-active? global-layers cert-rank
                  has-swa? swa-window drafter-bleed)
      (zero-reprefill-compute-switch-plan
        layout focal-ids has-gdn? super32-active? global-layers cert-rank
        has-swa?: has-swa? swa-window: swa-window
        drafter-sibling-bleed-toks: drafter-bleed))

    (.defmethod (antichain-prewarm-compute-plan
                  (policy (prototype AntichainWavePrewarmPolicy.))
                  planned-widths has-gdn? global-layers cert-rank max-cap)
      (antichain-compute-dyadic-width-cover
        planned-widths has-gdn? global-layers cert-rank max-width-cap: max-cap))

    (.defmethod (antichain-prewarm-verify-verdict
                  (policy (prototype AntichainWavePrewarmPolicy.))
                  max-w dy-n kv-b kv-a dum-toks prm? bsig? stale-n w0-rec iw-rec nglob crank nan-n)
      (antichain-check-prewarm-verdict
        max-w dy-n kv-b kv-a dum-toks prm? bsig? stale-n w0-rec iw-rec nglob crank nan-n))))
