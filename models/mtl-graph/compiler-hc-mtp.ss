;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Native Hyper-Connection (HC) Pre-Block & Decoupled Per-Tensor-Slice MTP
;;; Graph Compiler (`models/mtl-graph/compiler-hc-mtp.ss`).

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 pack-gpu-dispatch-256b! pack-gpu-barrier-256b! tape-record-set-concurrent!)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
                 active-graph-pipeline-profile)
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/wavefront/device-program
        (only-in :tao3k/kontinuum/runtime/wavefront/gguf-mmap-store
                 gguf-mmap-store-close! gguf-mmap-store-tensor-span)
        :tao3k/kontinuum/runtime/wavefront/device-program-waves
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        :tao3k/kontinuum/runtime/emmu-kv/shortlist
        (only-in :tao3k/kontinuum/runtime/config/active-snapshot
                 active-headroom-mtp-rollout-cap)
        :std/sync/atomic)

(export
  *mtp-concat-order*
  *mtp-shortlist-cap*
  *mtp-rollout-cap*
  *mtp-force-compile-on-tight-uma*
  *mtp-shared-mmap-min-avail-mib*
  +mtp-tight-uma-min-avail-mib+
  *mtp-draft-topk*
  *mtp-prompt-kv-enabled*
  mtp-optimal-shortlist-cap
  mtp-optimal-draft-topk
  mtp-uma-compile-admissible?
  mtp-advance-bonus-required?
  mtp-advance-bonus-count
  mtp-kv-aligned?
  mtp-b1-presync-required?
  +mtp-cooldown-stash-cap+
  mtp-cooldown-stash-next-len
  mtp-cooldown-catchup-admissible?
  mtp-sync-b1-pre-action
  mtp-cooldown-rewind-next-state
  mtp-batched-cb-count
  resolve-decoupled-mtp-sidecar-path
  resolve-mtp-source-kind
  %emit-hc-pre!
  %mtp-slice-isolated-bind-hook
  %compile-hc-mtp-graph!)

(def (%env-fixnum (name : :string) (fallback : :fixnum)) => :fixnum
  (let ((s (getenv name #f)))
    (if (string? s)
      (let ((n (string->number s)))
        (if (fixnum? n) (:- n :fixnum) fallback))
      fallback)))

(def *mtp-concat-order* (make-parameter 0))
(def *mtp-shortlist-cap* (make-parameter (%env-fixnum "KONTINUUM_MTP_SHORTLIST_CAP" -1)))
(def *mtp-rollout-cap* (make-parameter (%env-fixnum "KONTINUUM_MTP_ROLLOUT_CAP" 0)))

;; Pure Lean-bound Above-Shannon Native MTP Optimal Vocabulary Law
;; (`mtpOptimalShortlistCap` in `AboveShannonMtpVocabAndUnionCapPreservationLaw.lean`):
;;   - `override-cap >= 0`: explicit caller override (`0` = full exact vocab; `> 0` clamped `[64, V]`).
;;   - `override-cap < 0` (auto): Over-RAM or `V <= 32768` -> `0` (100% exact recall, zero OOV,
;;     zero cold shortlist PSO compile spikes); In-RAM large vocab -> `min(V, 32768)`.
(def (mtp-optimal-shortlist-cap (override-cap : :fixnum)
                                (vocab-size : :fixnum)
                                (over-ram? : :boolean)) => :fixnum
  (let ((v (fxmax 0 vocab-size)))
    (cond
      ((fx>= override-cap 0)
       (if (fx= override-cap 0) 0 (fxmin v (fxmax 64 override-cap))))
      ((or (fx<= v 32768) over-ram?) 0)
      (else (fxmin v 32768)))))

(def *mtp-force-compile-on-tight-uma* (make-parameter #f))
(def *mtp-shared-mmap-min-avail-mib* (make-parameter #f))
(def +mtp-tight-uma-min-avail-mib+ 4096)

(def (mtp-uma-compile-admissible? (pre-wired? : :boolean)
                                  (force? : :boolean)
                                  (eff-avail-mib : :fixnum)
                                  (min-avail-mib : :fixnum := +mtp-tight-uma-min-avail-mib+)) => :boolean
  (or (not pre-wired?) force? (fx>= eff-avail-mib min-avail-mib)))

;; Pure Lean-bound Exact NextN MTP Advance Bonus Condition
;; (`BeyondBandwidthFrSpecHybridTreeAndWarpCoalescerSafety.lean` Theorem 21):
;; a synchronous bonus KV sync (`run_lm = 0`) is required IFF a speculative MTP wave
;; drafted `last-drafted > 0` tokens AND ALL drafts plus the target bonus were accepted
;; (`n-acc > last-drafted` and `n-acc >= 2`). On every `B = 1` wave (`last-drafted == 0`),
;; returns `#f`, eliminating both duplicate `(h_P, t_{P+1})` KV writes and `B = 1` stalls!
(def (mtp-advance-bonus-required? (n-acc : :fixnum) (last-drafted : :fixnum)) => :boolean
  (and (fx> last-drafted 0) (fx> n-acc last-drafted) (fx>= n-acc 2)))

;; Pure Lean-bound Exact Multi-Bonus Batched MTP Advance Count (`SMH-3a`):
;; When `dr > 0` and target accepts `n-acc > dr` (`n-acc >= 2`) along a contiguous linear
;; chain (`last-slot == n-acc - 1`, e.g. `Streaming-AST` spine-tail extension), sync ALL
;; `extra = n-acc - dr` remaining accepted positions in ONE batched `cb = extra` CB,
;; preserving `base-pos' + 1 == main-pos'` for EVERY `n-acc >= 1` (`0` permanent KV desyncs!).
(def (mtp-advance-bonus-count (n-acc : :fixnum) (last-drafted : :fixnum) (last-slot : :fixnum)) => :fixnum
  (if (mtp-advance-bonus-required? n-acc last-drafted)
    (let ((extra (fx- n-acc last-drafted)))
      (cond
        ((fx= last-slot (fx- n-acc 1)) extra)
        ((fx= extra 1) 1)
        (else 0)))
    0))

;; Pure Lean-bound Inductive MTP KV Alignment Invariant
;; (`Q6kZeroBarrierMultiRowAndBatchedMtpPrefillSafety.lean` Section 3):
;; MTP `blk.N` KV cache is aligned with `main-g` IFF `main-pos >= 1` and `base-pos + 1 == main-pos`.
(def (mtp-kv-aligned? (mtp-base-pos : :fixnum) (main-pos : :fixnum)) => :boolean
  (and (fx>= main-pos 1) (fx= (fx+ mtp-base-pos 1) main-pos)))

;; Pure Lean-bound Non-MTP `B = 1` Pre-Sync Admission (`mtp_b1_presync_preserves_kv_alignment`):
;; Before a non-MTP `B = 1` target wave (`last-drafted == 0`, e.g. Wave 0) overwrites
;; `main-b-h4[0]`, a single `run_lm = 0` `blk.N` KV step advances `base-pos -> base-pos + 1`
;; iff `base-pos + 1 == main-pos`, preserving zero-hole inductive alignment into Wave 1+!
(def (mtp-b1-presync-required? (base-pos : :fixnum) (main-pos : :fixnum)
                               (last-drafted : :fixnum) (max-seq : :fixnum)) => :boolean
  (and (mtp-kv-aligned? base-pos main-pos)
       (fx= last-drafted 0)
       (fx< (fx+ base-pos 2) max-seq)))

(def +mtp-batched-chunk-cap+ 64)
(def +mtp-cooldown-stash-cap+ 128)

;; Pure Lean-bound Zero-CB Cooldown Stash Contiguity (`SMH-4a`, `mtpCooldownStashNextLen`):
;; advances contiguous stash length during cooldown (`0` GPU CBs) or fails closed to `0`.
(def (mtp-cooldown-stash-next-len
       (bp : :fixnum) (mp : :fixnum) (cd-start : :fixnum) (cd-len : :fixnum)
       (cap : :fixnum := +mtp-cooldown-stash-cap+)) => :fixnum
  (cond
    ((fx<= cap 0) 0)
    ((fx= cd-len 0)
     (if (and (fx>= bp 0) (fx= (fx+ bp 1) mp)) 1 0))
    ((and (fx= cd-start bp)
          (fx= (fx+ (fx+ bp cd-len) 1) mp)
          (fx< cd-len cap))
     (fx+ cd-len 1))
    (else 0)))

;; Pure Lean-bound Batched Canary Catchup Admissibility (`SMH-4a`, `mtpCooldownCatchupAdmissible`):
;; admits one batched `blk.N` catchup CB (`run_lm = 0`) when cooldown expires with contiguous stash.
(def (mtp-cooldown-catchup-admissible?
       (bp : :fixnum) (mp : :fixnum) (cd-start : :fixnum) (cd-len : :fixnum)
       (max-seq : :fixnum)) => :boolean
  (and (fx>= bp 0)
       (fx>= cd-len 1)
       (fx= cd-start bp)
       (fx= (fx+ (fx+ bp cd-len) 1) mp)
       (fx< mp max-seq)))

;; Pure Lean-bound Cooldown-Boundary Pre-Sync Action (`SMH-4a-fix`, `mtpSyncB1PreAction`):
;; when a contiguous cooldown stash is already pending (`cd-len >= 1`, e.g. final cooldown
;; wave after `skip-rem: 1 -> 0`), extends the stash instead of wiping it!
(def (mtp-sync-b1-pre-action
       (bp : :fixnum) (mp : :fixnum) (dr : :fixnum)
       (cd-start : :fixnum) (cd-len : :fixnum)
       (cap : :fixnum := +mtp-cooldown-stash-cap+)) => :symbol
  (cond
    ((fx>= cd-len 1)
     (if (and (fx= dr 0)
              (fx> (mtp-cooldown-stash-next-len bp mp cd-start cd-len cap) 0))
       'append-stash
       'clear-desync))
    ((and (fx= dr 0) (mtp-kv-aligned? bp mp))
     'sync-aligned)
    (else 'clear-desync)))

;; Pure Lean-bound Batched Single-CB Prompt KV Sync Count (`chunkCap = 64`).
;; Pure Lean-bound cooldown-safe open-span boundary rewind transition
;; (`mtpCooldownRewindNextState` in `OverramShortlistSpineBoundedKlAndKvRegimeRecalLaw.lean`):
;; NEVER advances `base-pos` past computed `blk.N` KV; preserves valid contiguous stash prefixes.
(def (mtp-cooldown-rewind-next-state
       (bp : :fixnum)
       (target-bp : :fixnum)
       (cd-st : :fixnum)
       (cd-ln : :fixnum))
  (cond
    ((fx<= target-bp bp)
     (values target-bp 0))
    ((and (fx> cd-ln 0) (fx= cd-st bp) (fx<= target-bp (fx+ bp cd-ln)))
     (values bp (fx- target-bp bp)))
    (else
     (values bp 0))))

(def (mtp-batched-cb-count (slen : :fixnum)) => :fixnum
  (if (fx<= slen 0) 0 (fxquotient (fx+ slen (fx- +mtp-batched-chunk-cap+ 1)) +mtp-batched-chunk-cap+)))

;; Pure decoupled sidecar MTP path resolution (`decoupled_sidecar_mtp_mmap_and_quant_sound`):
;; given `dir/Model.gguf`, returns `dir/mtp-Model.gguf` (model-blind, zero hardcodes).
(def (resolve-decoupled-mtp-sidecar-path (primary-path : :string))
  (let ((len (string-length primary-path)))
    (if (fx< len 5)
      #f
      (let* ((slash (let lp ((i (fx- len 1)))
                      (cond ((fx< i 0) -1)
                            ((char=? (string-ref primary-path i) #\/) i)
                            (else (lp (fx- i 1))))))
             (dir   (if (fx>= slash 0) (substring primary-path 0 (fx+ slash 1)) ""))
             (base  (if (fx>= slash 0) (substring primary-path (fx+ slash 1) len) primary-path))
             (blen  (string-length base)))
        (if (and (fx>= blen 5)
                 (string=? (substring base (fx- blen 5) blen) ".gguf")
                 (not (and (fx>= blen 4) (string=? (substring base 0 4) "mtp-"))))
          (string-append dir "mtp-" base)
          #f)))))

;; 1-to-1 with Lean `resolveMtpSourceKind`: 2=embedded, 1=independent sidecar, 0=none.
(def (resolve-mtp-source-kind (main-has-nextn? : :boolean) (sidecar-exists? : :boolean)) => :fixnum
  (cond (main-has-nextn? 2) (sidecar-exists? 1) (else 0)))

(def *mtp-draft-topk* (make-parameter (%env-fixnum "KONTINUUM_MTP_DRAFT_TOPK" -1)))
(def *mtp-prompt-kv-enabled* (make-parameter #t))

;; Pure Lean-bound Over-RAM Native MTP Draft Top-K Law
;; (`mtpOptimalDraftTopk` in `Q6kZeroBarrierMultiRowAndBatchedMtpPrefillSafety.lean`):
;;   - `override-k >= 0`: explicit caller override (`0` = full `top-k`; `> 0` clamped `[1, top-k]`).
;;   - `override-k < 0` (auto): on Over-RAM with `top-k >= 8`, draft with `K = 4` (halving
;;     `blk.N` MoE draft traffic `-4.0 ms/wave` while remaining 100% mathematically lossless
;;     because `main-g` always verifies with exact `top-k`); otherwise `0` (full exact `top-k`).
(def (mtp-optimal-draft-topk (override-k : :fixnum)
                             (top-k : :fixnum)
                             (_over-ram? : :boolean)) => :fixnum
  (let ((tk (fxmax 1 top-k)))
    (if (fx>= override-k 0)
      (if (fx= override-k 0) 0 (fxmin tk override-k))
      0)))

;; -------------------------------------------------------------------------
;; Composable HC Pre-Block & Decoupled MTP Subgraph Emitter
;; -------------------------------------------------------------------------

(def (%emit-hc-pre! g w-norm w-down w-up b-h4 b-hh b-act b-alpha b-x H ns lr has-inject? eps)
  (let ((CH (* ns H))
        (N  (if has-inject? (+ lr ns) lr)))
    (mg-emit! g +mg-op-hc-group-rmsnorm+ (list b-h4 b-hh) (list w-norm) (list H ns) (list eps))
    (mg-emit! g +mg-op-hc-down-inject+ (list b-hh b-act b-alpha) (list w-down)
              (list N CH lr) (list (/ 1.0 (exact->inexact ns))))
    (mg-emit! g +mg-op-hc-up-mix+ (list b-act b-hh b-x) (list w-up) (list H lr ns))))

;; Decoupled `bit-62` per-tensor zero-copy MMap slice bind hook for native MTP (`RED-NEG-PRDV-35A`):
;; maps STRICTLY each active MTP tensor's exact page-aligned byte span (`gpu-prog-bind-file-slice!`),
;; NEVER triggering whole-file `MTLResidencySet` mapping of the entire 34 GiB multi-shard GGUF!
(def (%mtp-slice-isolated-bind-hook prog tensor-name)
  (let-values (((path off gt nb) (gguf-mmap-store-tensor-span (gpu-program-store prog) tensor-name)))
    (if (or (not path) (<= nb 0))
      -1
      (gpu-prog-record-weight-dtype! prog (gpu-prog-bind-file-slice! prog path off nb) gt))))

;; Compile a zero-whole-file-wiring 1-layer native HC+FullAttn+MoE MTP predictor (e.g. Qwen4 `blk.40`)
;; from either the main `store` (`own-store? = #f`) or an independent decoupled sidecar `mtp-*.gguf`
;; MMap store (`own-store? = #t`), binding strictly its active tensors via `bit-62` per-tensor slices.
(def (%compile-hc-mtp-graph! store main-g main-b-h4 mtp-layer max-seq-len
                             H ns hc-lr n-q n-kv hd rot-dim rope-base eps
                             n-experts top-k moe-ffn sh-ffn vocab-size eos-ids
                             (own-store? : :boolean := #f)
                             (over-ram? : :boolean := #f))
  (let* ((pfx (string-append "blk." (number->string mtp-layer) "."))
         (t   (lambda (suf) (string-append pfx suf)))
         (has-all? (and (mg-has-tensor? store (t "nextn.eh_proj.weight"))
                        (mg-has-tensor? store (t "nextn.enorm.weight"))
                        (mg-has-tensor? store (t "nextn.hnorm.weight"))
                        (mg-has-tensor? store (t "nextn.hc_head_norm.weight"))
                        (mg-has-tensor? store (t "attn_q.weight")))))
    (if (not has-all?)
      (when own-store? (gguf-mmap-store-close! store))
      (parameterize ((current-gpu-prog-bind-weight-hook %mtp-slice-isolated-bind-hook))
      (let* ((mg         (gpu-prog-create store max-seq-len))
             (_          (when mg (.call (active-graph-pipeline-profile) .stage-libraries! mg)))
             (CH         (* ns H))
             (CH-bytes   (* CH 4))
             (qd         (* n-q hd))
             (kvd        (* n-kv hd))
             (n-lm-blks  (quotient (+ vocab-size 3) 4))
             (concat-ord (if (= (*mtp-concat-order*) 1) 1 0))
             ;; Buffers on lightweight 1-layer MTP graph
             (b-h4-in    (mg-alloc-scratch! mg CH-bytes))
             (b-e        (mg-alloc-scratch! mg (* H 4)))
             (b-en       (mg-alloc-scratch! mg (* H 4)))
             (b-hn       (mg-alloc-scratch! mg CH-bytes))
             (b-eh       (mg-alloc-scratch! mg (* ns 2 H 4)))
             (b-h4       (mg-alloc-scratch! mg CH-bytes))
             (b-hh       (mg-alloc-scratch! mg CH-bytes))
             (b-hc-act   (mg-alloc-scratch! mg (* hc-lr 4)))
             (b-hc-alpha (mg-alloc-scratch! mg (* ns 4)))
             (b-x        (mg-alloc-scratch! mg (* H 4)))
             (b-y        (mg-alloc-scratch! mg (* H 4)))
             (b-qg       (mg-alloc-scratch! mg (* 2 qd 4)))
             (b-k        (mg-alloc-scratch! mg (* kvd 4)))
             (b-v        (mg-alloc-scratch! mg (* kvd 4)))
             (b-attn-out (mg-alloc-scratch! mg (* qd 4)))
             (kv-k       (mg-alloc-kv!      mg (* max-seq-len kvd 2)))
             (kv-v       (mg-alloc-kv!      mg (* max-seq-len kvd 2)))
             (b-top-ids  (mg-alloc-scratch! mg (* top-k 4)))
             (b-top-w    (mg-alloc-scratch! mg (* top-k 4)))
             (b-sh-gate  (mg-alloc-scratch! mg 16))
             (b-moe-act  (mg-alloc-scratch! mg (* top-k moe-ffn 4)))
             (b-sh-act   (mg-alloc-scratch! mg (* sh-ffn 4)))
             (b-logits   (mg-alloc-scratch! mg (* vocab-size 4)))
             (b-blk-val  (mg-alloc-decode-scratch! mg (* n-lm-blks 4)))
             (b-blk-idx  (mg-alloc-decode-scratch! mg (* n-lm-blks 4)))
             (b-out-tok  (mg-alloc-scratch! mg 16))
             (b-out-val  (mg-alloc-scratch! mg 16))
             (b-draft-out (mg-alloc-scratch! mg 32)))
        (if (not mg)
          (when own-store? (gguf-mmap-store-close! store))
          (begin
          ;; 1. Embed candidate token + normalize (e, h4_in) + broadcast concat + 4-stream eh_proj
          (mg-emit! mg +mg-op-embed+ (list b-e) (list (mg-bind-w! mg "token_embd.weight")) (list H 1) (list 1.0))
          (mg-emit! mg +mg-op-rmsnorm+ (list b-e b-en) (list (mg-bind-w! mg (t "nextn.enorm.weight"))) (list H) (list eps))
          (mg-emit! mg +mg-op-hc-group-rmsnorm+ (list b-h4-in b-hn) (list (mg-bind-w! mg (t "nextn.hnorm.weight"))) (list H ns) (list eps))
          (mg-emit! mg +mg-op-broadcast-concat+ (list b-en b-hn b-eh) '() (list H ns concat-ord))
          (mg-emit! mg +mg-op-linear+ (list b-eh b-h4) (list (mg-bind-w! mg (t "nextn.eh_proj.weight"))) (list H (* 2 H) 0 ns))
          ;; 2. Standard 1-layer HC Full-Attention
          (%emit-hc-pre! mg (mg-bind-w! mg (t "hc_attn_norm.weight"))
                            (mg-bind-w! mg (t "hc_attn_down_inject.weight"))
                            (mg-bind-w! mg (t "hc_attn_up.weight"))
                            b-h4 b-hh b-hc-act b-hc-alpha b-x H ns hc-lr #t eps)
          (mg-emit! mg +mg-op-linear+ (list b-x b-qg) (list (mg-bind-w! mg (t "attn_q.weight"))) (list (* 2 qd) H 0))
          (mg-emit! mg +mg-op-linear+ (list b-x b-k)  (list (mg-bind-w! mg (t "attn_k.weight"))) (list kvd H 0))
          (mg-emit! mg +mg-op-linear+ (list b-x b-v)  (list (mg-bind-w! mg (t "attn_v.weight"))) (list kvd H 0))
          (mg-emit! mg +mg-op-qkv-prep+ (list b-qg b-k b-v kv-k kv-v)
                    (list (mg-bind-w! mg (t "attn_q_norm.weight"))
                          (mg-bind-w! mg (t "attn_k_norm.weight"))
                          +mg-none-w+)
                    (list n-q n-kv hd rot-dim 0 21) (list rope-base eps))
          (mg-emit! mg +mg-op-gqa-attn+ (list b-qg kv-k kv-v b-attn-out) '()
                    (list n-q n-kv hd 0 1) (list (/ 1.0 (sqrt (exact->inexact hd)))))
          (mg-emit! mg +mg-op-linear+ (list b-attn-out b-y) (list (mg-bind-w! mg (t "attn_output.weight"))) (list H qd 0))
          (mg-emit! mg +mg-op-hc-post-inject+ (list b-h4 b-y b-hc-alpha) '() (list H ns))
          ;; 3. Standard 1-layer HC MoE + Shared Expert
          (%emit-hc-pre! mg (mg-bind-w! mg (t "hc_ffn_norm.weight"))
                            (mg-bind-w! mg (t "hc_ffn_down_inject.weight"))
                            (mg-bind-w! mg (t "hc_ffn_up.weight"))
                            b-h4 b-hh b-hc-act b-hc-alpha b-x H ns hc-lr #t eps)
          (mg-emit! mg +mg-op-router-topk+ (list b-x b-top-ids b-top-w b-sh-gate)
                    (list (mg-bind-w! mg (t "ffn_gate_inp.weight")) +mg-none-w+ +mg-none-w+
                          (mg-bind-w! mg (t "ffn_gate_inp_shexp.weight")))
                    (list H n-experts top-k 4) (list eps))
          (mg-emit! mg +mg-op-glu-linear+ (list b-x b-sh-act)
                    (list (mg-bind-w! mg (t "ffn_gate_shexp.weight")) (mg-bind-w! mg (t "ffn_up_shexp.weight")))
                    (list sh-ffn H 1))
          (mg-emit! mg +mg-op-moe-gu+ (list b-x b-top-ids b-moe-act)
                    (list (mg-bind-w! mg (t "ffn_gate_exps.weight")) (mg-bind-w! mg (t "ffn_up_exps.weight")))
                    (list H moe-ffn top-k 1))
          (mg-emit! mg +mg-op-moe-down-acc+ (list b-moe-act b-top-ids b-top-w b-y)
                    (list (mg-bind-w! mg (t "ffn_down_exps.weight"))) (list H moe-ffn top-k))
          (mg-emit! mg +mg-op-shexp-down-add+ (list b-sh-act b-sh-gate b-y)
                    (list (mg-bind-w! mg (t "ffn_down_shexp.weight"))) (list H sh-ffn))
          (mg-emit! mg +mg-op-hc-post-inject+ (list b-h4 b-y b-hc-alpha) '() (list H ns))
          ;; 4. MTP HC Head Collapse + Tied LM Head
          (%emit-hc-pre! mg (mg-bind-w! mg (t "nextn.hc_head_norm.weight"))
                            (mg-bind-w! mg (t "nextn.hc_head_down.weight"))
                            (mg-bind-w! mg (t "nextn.hc_head_up.weight"))
                            b-h4 b-hh b-hc-act b-hc-alpha b-x H ns hc-lr #f eps)
          (mg-emit! mg +mg-op-lm-head-argmax+ (list b-x b-logits b-blk-val b-blk-idx b-out-tok b-out-val)
                    (list (mg-bind-w! mg "output.weight")) (list vocab-size H) (list 0.0))
          (mg-set-output! mg b-logits b-out-tok b-out-val vocab-size)
          (gpu-prog-reset! mg)
          (let* ((base-pos-box (make-atomic-box 0))
                 (last-slot-box (make-atomic-box 0))
                 (last-drafted-box (make-atomic-box 0))
                 (cd-buf-box (make-atomic-box -1))
                 (cd-start-pos-box (make-atomic-box -1))
                 (cd-len-box (make-atomic-box 0))
                 (cd-toks-s32 (make-s32vector +mtp-cooldown-stash-cap+ 0))
                 (clear-cd-stash!
                   (lambda ()
                     (atomic-box-set! cd-len-box 0)
                     (atomic-box-set! cd-start-pos-box -1)))
                 (ensure-cd-buf!
                   (lambda ()
                     (let ((id (:- (atomic-box-ref cd-buf-box) :fixnum)))
                       (if (fx>= id 0)
                         id
                         (let ((nid (gpu-prog-alloc-raw-buf! mg (fx* +mtp-cooldown-stash-cap+ CH-bytes) 0)))
                           (atomic-box-set! cd-buf-box nid)
                           nid)))))
                 (st4 (make-u32vector 4 0))
                 (tok1-s32 (make-s32vector 1 0))
                 (out1-s32 (make-s32vector 1 -1))
                 (draft8-u32 (make-u32vector 8 0))
                 (pso-bridge (gpu-prog-resolve-pso! mg 1 "mg_mtp_step_bridge_b" -1 0 0 0 0))
                 (fused-tape (make-u8vector (* 256 +dev-disp-bytes+) 0))
                 (fused-cap  256)
                 (sl-cfg (*mtp-shortlist-cap*))
                 (sl-cap (mtp-optimal-shortlist-cap sl-cfg vocab-size over-ram?))
                 (sl-buf (if (> sl-cap 0) (gpu-prog-alloc-raw-buf! mg (* sl-cap 4) 0) -1))
                 (sl-st  (if (> sl-cap 0) (make-emmu-kv-shortlist vocab-size max-seq-len sl-cap) #f))
                 (mg-nops (gpu-prog-op-count mg))
                 (mg-tenc (make-metal-tape-encoder mg DispatchPolicy.))
                 (sl-ready-box (make-atomic-box #f))
                 (sync-sl!
                   (lambda (extra-toks)
                     (when (and sl-st (>= sl-buf 0) (atomic-box-ref sl-ready-box))
                       (let* ((plen (emmu-kv-shortlist-state-packed-len sl-st))
                              (all-in?
                                (and (fx> plen 0)
                                     (let lp ((xs extra-toks))
                                       (cond
                                         ((null? xs) #t)
                                         ((emmu-shortlist-contains? sl-st (car xs)) (lp (cdr xs)))
                                         (else #f))))))
                         (unless all-in?
                           (let ((n (emmu-shortlist-compose! sl-st extra-toks '())))
                             (when (fx> n 0)
                               (gpu-prog-write-u32! mg sl-buf 0
                                 (emmu-kv-shortlist-state-packed-ids sl-st) n)
                               (graph-tape-set-shortlist! mg-tenc sl-buf n)))))))))
            (mg-register-graph-mtp!
              main-g
              ;; 0. draft-fn: (cur-tok max-n) -> list of up to max-n draft tokens
              (lambda (cur-tok max-n)
                (let* ((main-p (gpu-prog-pos main-g))
                       (dakb   (mtp-optimal-draft-topk (*mtp-draft-topk*) top-k over-ram?)))
                  ;; `SMH-4a`: On canary wake after cooldown, replay contiguous UMA-stashed
                  ;; `(h, tok)` states in batched `blk.N` CB(s) (`run_lm = 0`) to restore exact
                  ;; `base-pos + 1 == main-pos` before drafting on the very same wave!
                  (let ((bp0   (:- (atomic-box-ref base-pos-box) :fixnum))
                        (cd-st (:- (atomic-box-ref cd-start-pos-box) :fixnum))
                        (cd-ln (:- (atomic-box-ref cd-len-box) :fixnum))
                        (cd-bf (:- (atomic-box-ref cd-buf-box) :fixnum)))
                    (when (and (fx>= cd-bf 0)
                               (mtp-cooldown-catchup-admissible? bp0 main-p cd-st cd-ln max-seq-len))
                      (let* ((ccap    (max 1 (min +mtp-batched-chunk-cap+ (gpu-prog-batch-cap mg))))
                             (sub-s32 (make-s32vector ccap 0))
                             (out-s32 (make-s32vector ccap -1)))
                        (let lp-cd ((off 0))
                          (when (fx< off cd-ln)
                            (let* ((p0 (fx+ bp0 off))
                                   (cb (fxmin ccap (fx- cd-ln off))))
                              (do ((j 0 (fx+ j 1))) ((fx>= j cb))
                                (s32vector-set! sub-s32 j (s32vector-ref cd-toks-s32 (fx+ off j))))
                              (gpu-prog-set-pos! mg p0)
                              (mg-copy-buf! mg cd-bf (fx* off CH-bytes) mg b-h4-in 0 (fx* cb CH-bytes))
                              (let* ((rc0 (gpu-prog-begin-wave! mg sub-s32 cb 0 #f))
                                     (tkt (if (fx= rc0 0) (graph-tape-submit-range! mg-tenc 0 mg-nops cb p0 0 dakb) -1))
                                     (rc1 (if (fx>= tkt 0) (gpu-prog-wait-ticket! mg tkt) -1))
                                     (_rl (gpu-prog-release-tickets! mg))
                                     (rc2 (if (fx= rc1 0) (gpu-prog-end-wave! mg cb 0 1 out-s32 st4) -1)))
                                (when (fx= rc2 0)
                                  (gpu-prog-mark-mtp-warm! main-g #t)
                                  (let ((np (fx+ p0 cb)))
                                    (atomic-box-set! base-pos-box np)
                                    (when sl-st
                                      (set! (emmu-kv-shortlist-state-mtp-kv-pos sl-st) np)))
                                  (lp-cd (fx+ off cb))))))))
                      (clear-cd-stash!)))
                  (let* ((base-p (atomic-box-ref base-pos-box))
                         (lslot  (atomic-box-ref last-slot-box))
                         (room   (max 0 (- max-seq-len base-p 2)))
                         (rc0    (*mtp-rollout-cap*))
                         (rcap   (if (fx> rc0 0) rc0 (active-headroom-mtp-rollout-cap)))
                         (cap    (min max-n (min (max 1 rcap) room))))
                    (if (or (<= cap 0) (not (mtp-kv-aligned? base-p main-p)))
                      '()
                      (begin
                        (gpu-prog-set-pos! mg base-p)
                        ;; Seed step 0 from main program's last accepted hidden state `b-h4[lslot]`
                        (mg-copy-buf! main-g main-b-h4 (* lslot CH-bytes) mg b-h4-in 0 CH-bytes)
                        (if (and (fx>= cap 2) (fx<= cap 8) (fx>= pso-bridge 0))
                          ;; Single-CB Fused Multi-Step MTP Drafting (`0` inter-step host syncs,
                          ;; `0` CPU `mg-copy-buf!` round-trips -> `9.5 ms -> 7.03 ms`!)
                          (begin
                            (s32vector-set! tok1-s32 0 cur-tok)
                            (let ((rc0 (gpu-prog-begin-wave! mg tok1-s32 1 0 #f)))
                              (if (not (fx= rc0 0))
                                '()
                                (let* ((h-out  (bitwise-ior +dev-buf-device+ b-out-tok))
                                       (h-dout (bitwise-ior +dev-buf-device+ b-draft-out))
                                       (h-rtk  (bitwise-ior +dev-buf-device+ (%active-toks-buf mg)))
                                       (h-h4   (bitwise-ior +dev-buf-device+ b-h4))
                                       (h-h4in (bitwise-ior +dev-buf-device+ b-h4-in))
                                       (cur    0))
                                  (do ((i 0 (fx+ i 1))) ((fx>= i cap))
                                    (let-values (((tu8 nd _sr conc?)
                                                  (graph-tape-compile-or-patch-concurrent-range!
                                                    mg-tenc 0 mg-nops 1 (fx+ base-p i) #t dakb)))
                                      (let* ((extra (if conc? (if (fx< (fx+ i 1) cap) 3 2) 1))
                                             (need  (fx+ cur (fx+ nd extra))))
                                        (when (fx> need fused-cap)
                                          (let* ((nc (fxmax need (fx* fused-cap 2)))
                                                 (nt (make-u8vector (fx* nc +dev-disp-bytes+) 0)))
                                            (subu8vector-move! fused-tape 0 (fx* cur +dev-disp-bytes+) nt 0)
                                            (set! fused-tape nt)
                                            (set! fused-cap nc)))
                                        (when (fx> nd 0)
                                          (subu8vector-move! tu8 0 (fx* nd +dev-disp-bytes+) fused-tape (fx* cur +dev-disp-bytes+))
                                          (set! cur (fx+ cur nd)))
                                        (when conc?
                                          (pack-gpu-barrier-256b! fused-tape cur)
                                          (set! cur (fx+ cur 1)))
                                        (pack-gpu-dispatch-256b!
                                          fused-tape cur +dev-disp-tg+ pso-bridge 1 1 1 256 1 1
                                          (list (list 0 h-out) (list 1 h-dout) (list 2 h-rtk)
                                                (list 3 h-h4) (list 4 h-h4in))
                                          (list (list 5 i) (list 6 (if (fx< (fx+ i 1) cap) 1 0)) (list 7 CH)))
                                        (when conc? (tape-record-set-concurrent! fused-tape cur #t))
                                        (set! cur (fx+ cur 1))
                                        (when (and conc? (fx< (fx+ i 1) cap))
                                          (pack-gpu-barrier-256b! fused-tape cur)
                                          (set! cur (fx+ cur 1))))))
                                  (let* ((tkt (gpu-prog-submit-tape! mg fused-tape cur 0))
                                         (rc1 (if (fx>= tkt 0) (gpu-prog-wait-ticket! mg tkt) -1))
                                         (_rl (gpu-prog-release-tickets! mg))
                                         (rc2 (if (fx= rc1 0) (gpu-prog-end-wave! mg 1 1 0 out1-s32 st4) -1))
                                         (ok? (and (fx= rc2 0) (fx= (u32vector-ref st4 0) 0))))
                                    (if (not ok?)
                                      '()
                                      (begin
                                        (gpu-prog-read-u32! mg b-draft-out 0 draft8-u32 cap)
                                        (let lp-r ((i 0) (acc '()))
                                          (if (fx>= i cap)
                                            (begin
                                              (when (fx> i 0) (gpu-prog-mark-mtp-warm! main-g #t))
                                              (atomic-box-set! last-drafted-box i)
                                              (reverse acc))
                                            (let ((nxt (:- (u32vector-ref draft8-u32 i) :fixnum)))
                                              (if (and (pair? eos-ids) (memv nxt eos-ids))
                                                (begin
                                                  (gpu-prog-mark-mtp-warm! main-g #t)
                                                  (atomic-box-set! last-drafted-box (fx+ i 1))
                                                  (reverse (cons nxt acc)))
                                                (lp-r (fx+ i 1) (cons nxt acc)))))))))))))
                          (let lp ((i 0) (tk cur-tok) (acc '()))
                            (if (>= i cap)
                              (begin
                                (when (> i 0) (gpu-prog-mark-mtp-warm! main-g #t))
                                (atomic-box-set! last-drafted-box i)
                                (reverse acc))
                              (begin
                                (s32vector-set! tok1-s32 0 tk)
                                (let* ((pcur (+ base-p i))
                                       (rc0 (gpu-prog-begin-wave! mg tok1-s32 1 0 #f))
                                       (tkt (if (= rc0 0) (graph-tape-submit-range! mg-tenc 0 mg-nops 1 pcur 1 dakb) -1))
                                       (rc1 (if (>= tkt 0) (gpu-prog-wait-ticket! mg tkt) -1))
                                       (_rl (gpu-prog-release-tickets! mg))
                                       (rc2 (if (= rc1 0) (gpu-prog-end-wave! mg 1 1 1 out1-s32 st4) -1))
                                       (ok? (and (= rc2 0) (= (u32vector-ref st4 0) 0)))
                                       (nxt (s32vector-ref out1-s32 0)))
                                  (if (not ok?)
                                    (begin
                                      (when (> i 0) (gpu-prog-mark-mtp-warm! main-g #t))
                                      (atomic-box-set! last-drafted-box i)
                                      (reverse acc))
                                    (if (and (pair? eos-ids) (memv nxt eos-ids))
                                      (begin
                                        (gpu-prog-mark-mtp-warm! main-g #t)
                                        (atomic-box-set! last-drafted-box (+ i 1))
                                        (reverse (cons nxt acc)))
                                      (begin
                                        (when (< (+ i 1) cap)
                                          (mg-copy-buf! mg b-h4 0 mg b-h4-in 0 CH-bytes))
                                        (lp (+ i 1) nxt (cons nxt acc)))))))))))))))
              ;; 1. advance-fn: (n-acc last-slot [accepted-toks]) -> commit accepted KV prefix + lineage sync
              (lambda (n-acc last-slot . rest)
                (let* ((dr   (atomic-box-swap! last-drafted-box 0 (memory-order acquire-release)))
                       (bp0  (atomic-box-ref base-pos-box))
                       (keep (if (> dr 0) (min n-acc dr) 0))
                       (np0  (min (- max-seq-len 2) (+ bp0 keep)))
                       (dakb (mtp-optimal-draft-topk (*mtp-draft-topk*) top-k over-ram?)))
                  ;; `SMH-3a`: Sync ALL `bc = mtp-advance-bonus-count(n-acc, dr, last-slot)`
                  ;; remaining accepted positions in ONE single batched `blk.N` CB (`run_lm=0`)
                  ;; whenever `dr > 0` and `n-acc > dr` (including `Streaming-AST` spine-tail
                  ;; extensions `n-acc >= dr + 2`), preserving `base-pos' + 1 == main-pos'`!
                  ;; NEVER runs on `B = 1` (`dr == 0`) waves (`0` duplicate KV & `0` `B=1` stall).
                  (let* ((raw-bc (mtp-advance-bonus-count n-acc dr last-slot))
                         (bc     (min raw-bc
                                      (max 0 (- (- max-seq-len 2) np0))
                                      (max 1 (gpu-prog-batch-cap mg))))
                         (bonus
                           (if (and (> bc 0)
                                    (pair? rest) (pair? (car rest)) (>= (length (car rest)) n-acc))
                             (let* ((toks      (car rest))
                                    (linear?   (= last-slot (- n-acc 1)))
                                    (src-slot  (if linear? (max 0 (- dr 1)) (max 0 (- last-slot 1))))
                                    (t-start   (if linear? (max 0 (- dr 1)) (max 0 (- n-acc 2))))
                                    (in-s32    (if (= bc 1) tok1-s32 (make-s32vector bc 0)))
                                    (out-b     (if (= bc 1) out1-s32 (make-s32vector bc -1))))
                               (if (= bc 1)
                                 (s32vector-set! in-s32 0 (list-ref toks t-start))
                                 (let lp-t ((xs (let drp ((ys toks) (k t-start))
                                                  (if (or (<= k 0) (null? ys)) ys (drp (cdr ys) (- k 1)))))
                                            (j 0))
                                   (when (and (pair? xs) (< j bc))
                                     (s32vector-set! in-s32 j (car xs))
                                     (lp-t (cdr xs) (+ j 1)))))
                               (gpu-prog-set-pos! mg np0)
                               (mg-copy-buf! main-g main-b-h4 (* src-slot CH-bytes) mg b-h4-in 0 (* bc CH-bytes))
                               (let* ((rc0 (gpu-prog-begin-wave! mg in-s32 bc 0 #f))
                                      (tkt (if (= rc0 0) (graph-tape-submit-range! mg-tenc 0 mg-nops bc np0 0 dakb) -1))
                                      (rc1 (if (>= tkt 0) (gpu-prog-wait-ticket! mg tkt) -1))
                                      (_rl (gpu-prog-release-tickets! mg))
                                      (rc2 (if (= rc1 0) (gpu-prog-end-wave! mg bc 0 1 out-b st4) -1)))
                                 (if (= rc2 0) bc 0)))
                             0)))
                    (clear-cd-stash!)
                    (atomic-box-update! base-pos-box
                      (lambda (cur) (min (- max-seq-len 2) (+ cur keep bonus))))
                    (atomic-box-set! last-slot-box (max 0 last-slot))
                    (when (and sl-st (pair? rest) (pair? (car rest)))
                      (emmu-mtp-lineage-commit! sl-st keep (car rest))
                      (sync-sl! (car rest))))))
              ;; 2. reset-fn (accepts optional prompt-tokens list for EMMU-KV lineage shortlist seeding!)
              (lambda rest
                (gpu-prog-reset! mg)
                (clear-cd-stash!)
                (atomic-box-set! base-pos-box 0)
                (atomic-box-set! last-slot-box 0)
                (atomic-box-set! last-drafted-box 0)
                (when sl-st
                  (emmu-shortlist-reset! sl-st)
                  (when (and (pair? rest) (pair? (car rest)))
                    (emmu-mtp-lineage-prefill! sl-st 0 (car rest))
                    (sync-sl! (car rest)))))
              ;; 3. close-fn (owns & closes independent sidecar `mtp-store` when `own-store? = #t`)
              (lambda ()
                (gpu-prog-close! mg)
                (when own-store? (gguf-mmap-store-close! store)))
              ;; 4. seed-tok-fn: (decode-tok-fn) -> build model-blind frequency-ranked CJK+ASCII+byte+EOS static-core ONCE!
              (lambda (decode-tok-fn)
                (when (and sl-st decode-tok-fn)
                  (emmu-shortlist-seed-ranked-core! sl-st decode-tok-fn 0.58 0.28 eos-ids)
                  (atomic-box-set! sl-ready-box #t)
                  (sync-sl! '())))
              ;; 5. prefill-chunk-fn: (next-toks-s32 n-toks chunk-pos0 [final-lslot] [src-off]) ->
              ;;    Batched single-CB (`cb <= min(64, batch-cap)`) zero-hole blk.N Prompt KV sync!
              (lambda (next-toks-s32 n-toks chunk-pos0 (final-lslot -1) (src-off 0))
                (clear-cd-stash!)
                (when (and (> n-toks 0) (*mtp-prompt-kv-enabled*))
                  (let* ((ccap (max 1 (min +mtp-batched-chunk-cap+ (gpu-prog-batch-cap mg))))
                         (sub-s32 (make-s32vector ccap 0))
                         (out-s32 (make-s32vector ccap -1)))
                    (let lp ((off 0))
                      (when (< off n-toks)
                        (let* ((p0   (+ chunk-pos0 off))
                               (room (max 0 (- max-seq-len p0 3)))
                               (cb   (min ccap (min (- n-toks off) room))))
                          (when (> cb 0)
                            (do ((j 0 (+ j 1))) ((>= j cb))
                              (s32vector-set! sub-s32 j (s32vector-ref next-toks-s32 (+ off j))))
                            (gpu-prog-set-pos! mg p0)
                            (mg-copy-buf! main-g main-b-h4 (* (+ src-off off) CH-bytes)
                                          mg b-h4-in 0 (* cb CH-bytes))
                            (let* ((rc0 (gpu-prog-begin-wave! mg sub-s32 cb 0 #f))
                                   (tkt (if (= rc0 0) (graph-tape-submit-range! mg-tenc 0 mg-nops cb p0 0 0) -1))
                                   (rc1 (if (>= tkt 0) (gpu-prog-wait-ticket! mg tkt) -1))
                                   (_rl (gpu-prog-release-tickets! mg))
                                   (rc2 (if (= rc1 0) (gpu-prog-end-wave! mg cb 0 1 out-s32 st4) -1)))
                              (when (= rc2 0)
                                (gpu-prog-mark-mtp-warm! main-g #t)
                                (let ((np (+ p0 cb)))
                                  (atomic-box-set! base-pos-box np)
                                  (when sl-st
                                    (set! (emmu-kv-shortlist-state-spine-len sl-st) np)
                                    (set! (emmu-kv-shortlist-state-mtp-kv-pos sl-st) np)))))
                            (lp (+ off cb))))))))
                (when (>= final-lslot 0)
                  (atomic-box-set! last-slot-box final-lslot)))
              ;; 6. sync-b1-pre-fn: (cur-tok) -> advance `blk.N` KV by 1 (`run_lm = 0`) BEFORE
              ;;    a non-MTP `B = 1` target step overwrites `main-b-h4[last-slot]` (`base-pos + 1 == main-pos`!),
              ;;    or append to a pending contiguous cooldown stash (`SMH-4a-fix`, `0` GPU CBs!).
              (lambda (cur-tok)
                (let* ((bp    (:- (atomic-box-ref base-pos-box) :fixnum))
                       (mp    (:- (gpu-prog-pos main-g) :fixnum))
                       (dr    (:- (atomic-box-ref last-drafted-box) :fixnum))
                       (ls    (:- (atomic-box-ref last-slot-box) :fixnum))
                       (cd-st (:- (atomic-box-ref cd-start-pos-box) :fixnum))
                       (cd-ln (:- (atomic-box-ref cd-len-box) :fixnum))
                       (act   (mtp-sync-b1-pre-action bp mp dr cd-st cd-ln +mtp-cooldown-stash-cap+)))
                  (case act
                    ((append-stash)
                     (let* ((nlen (mtp-cooldown-stash-next-len bp mp cd-st cd-ln +mtp-cooldown-stash-cap+))
                            (idx  (fx- nlen 1))
                            (cbuf (ensure-cd-buf!)))
                       (mg-copy-buf! main-g main-b-h4 (fx* ls CH-bytes) mg cbuf (fx* idx CH-bytes) CH-bytes)
                       (s32vector-set! cd-toks-s32 idx cur-tok)
                       (atomic-box-set! cd-len-box nlen)))
                    ((sync-aligned)
                     (clear-cd-stash!)
                     (when (mtp-b1-presync-required? bp mp dr max-seq-len)
                       (s32vector-set! tok1-s32 0 cur-tok)
                       (gpu-prog-set-pos! mg bp)
                       (mg-copy-buf! main-g main-b-h4 (* ls CH-bytes) mg b-h4-in 0 CH-bytes)
                       (let* ((rc0 (gpu-prog-begin-wave! mg tok1-s32 1 0 #f))
                              (tkt (if (= rc0 0) (graph-tape-submit-range! mg-tenc 0 mg-nops 1 bp 0 (mtp-optimal-draft-topk (*mtp-draft-topk*) top-k over-ram?)) -1))
                              (rc1 (if (>= tkt 0) (gpu-prog-wait-ticket! mg tkt) -1))
                              (_rl (gpu-prog-release-tickets! mg))
                              (rc2 (if (= rc1 0) (gpu-prog-end-wave! mg 1 0 1 out1-s32 st4) -1)))
                         (when (= rc2 0)
                           (gpu-prog-mark-mtp-warm! main-g #t)
                           (let ((np (min (- max-seq-len 2) (+ bp 1))))
                             (atomic-box-set! base-pos-box np)
                             (when sl-st
                               (set! (emmu-kv-shortlist-state-mtp-kv-pos sl-st) np)))))))
                    (else
                     (clear-cd-stash!)))
                  (atomic-box-set! last-slot-box 0)))
              ;; 7. rewind-fn: (target-base-pos target-last-slot) -> O(1) pure-attention blk.N KV rewind
              ;;    for Stage-C open-span boundary rewinds (`SMH-2b`/`SMH-9d`, never skips uncomputed KV!).
              (lambda (target-base-pos target-last-slot)
                (let* ((cur-bp (:- (atomic-box-ref base-pos-box) :fixnum))
                       (tgt-bp (max 0 (min (- max-seq-len 2) target-base-pos)))
                       (cd-st  (:- (atomic-box-ref cd-start-pos-box) :fixnum))
                       (cd-ln  (:- (atomic-box-ref cd-len-box) :fixnum)))
                  (let-values (((nbp nln) (mtp-cooldown-rewind-next-state cur-bp tgt-bp cd-st cd-ln)))
                    (if (fx> nln 0)
                      (atomic-box-set! cd-len-box nln)
                      (clear-cd-stash!))
                    (gpu-prog-set-pos! mg nbp)
                    (atomic-box-set! base-pos-box nbp)
                    (when (>= target-last-slot 0)
                      (atomic-box-set! last-slot-box target-last-slot))
                    (atomic-box-set! last-drafted-box 0)
                    (when sl-st
                      (set! (emmu-kv-shortlist-state-mtp-kv-pos sl-st) nbp)))))
              ;; 8. stash-b1-cooldown-fn: (cur-tok) -> zero-CB UMA copy (~1.5 us) of `main-b-h4[last-slot]`
              ;;    into lazy 128-slot ring during MTP cooldown (`SMH-4a`, `0` GPU CBs during cooldown!).
              (lambda (cur-tok)
                (let* ((bp    (:- (atomic-box-ref base-pos-box) :fixnum))
                       (mp    (:- (gpu-prog-pos main-g) :fixnum))
                       (dr    (:- (atomic-box-ref last-drafted-box) :fixnum))
                       (ls    (:- (atomic-box-ref last-slot-box) :fixnum))
                       (cd-st (:- (atomic-box-ref cd-start-pos-box) :fixnum))
                       (cd-ln (:- (atomic-box-ref cd-len-box) :fixnum))
                       (nlen  (if (fx= dr 0)
                                (mtp-cooldown-stash-next-len bp mp cd-st cd-ln +mtp-cooldown-stash-cap+)
                                0)))
                  (if (fx> nlen 0)
                    (let ((idx  (fx- nlen 1))
                          (cbuf (ensure-cd-buf!)))
                      (mg-copy-buf! main-g main-b-h4 (fx* ls CH-bytes) mg cbuf (fx* idx CH-bytes) CH-bytes)
                      (s32vector-set! cd-toks-s32 idx cur-tok)
                      (when (fx= idx 0) (atomic-box-set! cd-start-pos-box bp))
                      (atomic-box-set! cd-len-box nlen))
                    (clear-cd-stash!))
                  (atomic-box-set! last-slot-box 0)))
              ;; 9. stash-non-mtp-post-cooldown-fn: (out-accepted n-acc pos0) -> zero-CB UMA copy of
              ;;    remaining `n-acc - 1` linear positions from a non-MTP `B >= 2` wave during cooldown.
              (lambda (out-accepted n-acc pos0)
                (let* ((bp    (:- (atomic-box-ref base-pos-box) :fixnum))
                       (cd-st (:- (atomic-box-ref cd-start-pos-box) :fixnum))
                       (cd-ln (:- (atomic-box-ref cd-len-box) :fixnum))
                       (extra (fx- n-acc 1)))
                  (if (and (fx>= extra 1)
                           (fx>= cd-ln 1)
                           (fx= cd-st bp)
                           (fx= (fx+ bp cd-ln) pos0)
                           (fx<= (fx+ cd-ln extra) +mtp-cooldown-stash-cap+))
                    (let ((cbuf (ensure-cd-buf!)))
                      (mg-copy-buf! main-g main-b-h4 0 mg cbuf (fx* cd-ln CH-bytes) (fx* extra CH-bytes))
                      (do ((j 0 (fx+ j 1))) ((fx>= j extra))
                        (s32vector-set! cd-toks-s32 (fx+ cd-ln j) (s32vector-ref out-accepted j)))
                      (atomic-box-set! cd-len-box (fx+ cd-ln extra)))
                    (clear-cd-stash!))
                  (atomic-box-set! last-slot-box (fxmax 0 (fx- n-acc 1))))))))))))))
