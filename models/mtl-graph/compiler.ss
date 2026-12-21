;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified POO-Prototype -> Single-CB Metal Graph Compiler
;;; (`models/mtl-graph/compiler.ss`).
;;;
;;; Compiles ANY POO prototype adhering to `ModelGraphContract` (authored in
;;; Scheme or decoded from L1 JSON via `json-proto`) into a zero-overhead
;;; single-command-buffer Metal execution plan, plus its Scheme chat template.
;;; Zero per-model C/ObjC code and zero duplicated per-version graph loops!

(import (only-in :clan/poo/object .@ .+ .call)
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        (only-in :clan/poo/type validate)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
                 active-graph-pipeline-profile)
        (only-in :tao3k/kontinuum/std/contracts/substrate-residency-port-capability
                 substrate-sparse-expert-create-controller
                 substrate-sparse-expert-register-spine!
                 substrate-sparse-expert-register!
                 substrate-sparse-expert-partition-micro-waves)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-effective-avail-mib)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-file-exists?)
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/models/mtl-graph/chat-templates
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/profiles/inference/model-graph-contract
        :tao3k/kontinuum/runtime/wavefront/device-program
        (only-in :tao3k/kontinuum/runtime/wavefront/gguf-mmap-store
                 gguf-mmap-store-open gguf-mmap-store-close! gguf-mmap-store-tensor-span)
        :tao3k/kontinuum/runtime/wavefront/device-program-waves
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        :tao3k/kontinuum/runtime/emmu-kv/shortlist
        (only-in :tao3k/kontinuum/runtime/config/cli-bridge
                 active-headroom-mtp-min-avail-mib active-headroom-mtp-rollout-cap)
        :std/sync/atomic)

(export
  *mtp-shortlist-cap*
  *mtp-rollout-cap*
  *mtp-force-compile-on-tight-uma*
  *mtp-shared-mmap-min-avail-mib*
  mtp-optimal-shortlist-cap
  mtp-uma-compile-admissible?
  mtp-advance-bonus-required?
  mtp-kv-aligned?
  mtp-b1-presync-required?
  mtp-batched-cb-count
  resolve-decoupled-mtp-sidecar-path
  resolve-mtp-source-kind
  compile-model-proto->builder
  compile-model-sparse-residency-controller
  register-model-proto!
  register-model-json-file!)

(def *mtp-concat-order* (make-parameter 0))
(def *mtp-shortlist-cap* (make-parameter -1))
(def *mtp-rollout-cap* (make-parameter 0))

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

;; Pure Lean-bound Batched Single-CB Prompt KV Sync Count (`chunkCap = 64`).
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
(def *mtp-draft-topk* (make-parameter 0))
(def *mtp-prompt-kv-enabled* (make-parameter #t))

;; -------------------------------------------------------------------------
;; 1. Sparse-Expert Residency Controller & Chat Template Delegation
;; -------------------------------------------------------------------------

;; Portable MoE Sparse-Expert Residency Controller builder (`REQ-DELC-59`):
;; registers spine weights as `SpineLocked` and all `(layer, expert)` slots for
;; C4-ordered lazy eviction + unbounded micro-wave partitioning (`B > 64`).
(def (compile-model-sparse-residency-controller (n-layers : :fixnum)
                                                (n-experts : :fixnum)
                                                (expert-bytes : :fixnum)
                                                (spine-bytes : :fixnum)
                                                (budget-bytes : :fixnum))
  (let ((ctrl (substrate-sparse-expert-create-controller (max 1 budget-bytes))))
    (substrate-sparse-expert-register-spine! ctrl 'model-spine (max 0 spine-bytes))
    (do ((l 0 (fx+ l 1))) ((fx>= l n-layers))
      (do ((e 0 (fx+ e 1))) ((fx>= e n-experts))
        (substrate-sparse-expert-register! ctrl l e (max 1 expert-bytes))))
    ctrl))

;; -------------------------------------------------------------------------
;; 2. Composable Subgraph Emitters (HC / PLE / Attention / FFN)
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
             (b-out-val  (mg-alloc-scratch! mg 16)))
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
          (mg-emit! mg +mg-op-moe-gu+ (list b-x b-top-ids b-moe-act)
                    (list (mg-bind-w! mg (t "ffn_gate_exps.weight")) (mg-bind-w! mg (t "ffn_up_exps.weight")))
                    (list H moe-ffn top-k 1))
          (mg-emit! mg +mg-op-moe-down-acc+ (list b-moe-act b-top-ids b-top-w b-y)
                    (list (mg-bind-w! mg (t "ffn_down_exps.weight"))) (list H moe-ffn top-k))
          (mg-emit! mg +mg-op-glu-linear+ (list b-x b-sh-act)
                    (list (mg-bind-w! mg (t "ffn_gate_shexp.weight")) (mg-bind-w! mg (t "ffn_up_shexp.weight")))
                    (list sh-ffn H 1))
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
                 (st4 (make-u32vector 4 0))
                 (tok1-s32 (make-s32vector 1 0))
                 (out1-s32 (make-s32vector 1 -1))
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
                       (let ((n (emmu-shortlist-compose! sl-st extra-toks '())))
                         (when (> n 0)
                           (gpu-prog-write-u32! mg sl-buf 0
                             (emmu-kv-shortlist-state-packed-ids sl-st) n)
                           (graph-tape-set-shortlist! mg-tenc sl-buf n)))))))
            (mg-register-graph-mtp!
              main-g
              ;; 0. draft-fn: (cur-tok max-n) -> list of up to max-n draft tokens
              (lambda (cur-tok max-n)
                (let* ((base-p (atomic-box-ref base-pos-box))
                       (main-p (gpu-prog-pos main-g))
                       (lslot  (atomic-box-ref last-slot-box))
                       (room   (max 0 (- max-seq-len base-p 2)))
                       (rc0    (*mtp-rollout-cap*))
                       (rcap   (if (fx> rc0 0) rc0 (active-headroom-mtp-rollout-cap)))
                       (dakb   (*mtp-draft-topk*))
                       (cap    (min max-n (min (max 1 rcap) room))))
                  (if (or (<= cap 0) (not (mtp-kv-aligned? base-p main-p)))
                    '()
                    (begin
                      (gpu-prog-set-pos! mg base-p)
                      ;; Seed step 0 from main program's last accepted hidden state `b-h4[lslot]`
                      (mg-copy-buf! main-g main-b-h4 (* lslot CH-bytes) mg b-h4-in 0 CH-bytes)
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
                                    (mg-copy-buf! mg b-h4 0 mg b-h4-in 0 CH-bytes)
                                    (lp (+ i 1) nxt (cons nxt acc)))))))))))))
              ;; 1. advance-fn: (n-acc last-slot [accepted-toks]) -> commit accepted KV prefix + lineage sync
              (lambda (n-acc last-slot . rest)
                (let* ((dr   (atomic-box-swap! last-drafted-box 0 (memory-order acquire-release)))
                       (bp0  (atomic-box-ref base-pos-box))
                       (keep (if (> dr 0) (min n-acc dr) 0))
                       (np0  (min (- max-seq-len 2) (+ bp0 keep)))
                       (dakb (*mtp-draft-topk*)))
                  ;; Only run the synchronous bonus KV sync (`run_lm=0`) when a speculative MTP
                  ;; wave (`dr > 0`) accepted ALL drafts plus the bonus token (`n-acc > dr >= 1`);
                  ;; NEVER run on `B = 1` (`dr == 0`) waves (zero duplicate KV & zero `B=1` stall!).
                  (let ((bonus
                          (if (and (mtp-advance-bonus-required? n-acc dr) (< (+ np0 2) max-seq-len)
                                   (pair? rest) (pair? (car rest)) (>= (length (car rest)) n-acc))
                            (let* ((toks (car rest))
                                   (prev-tok (if (>= n-acc 2) (list-ref toks (- n-acc 2)) (car toks)))
                                   (prev-slot (max 0 (- last-slot 1))))
                              (s32vector-set! tok1-s32 0 prev-tok)
                              (gpu-prog-set-pos! mg np0)
                              (mg-copy-buf! main-g main-b-h4 (* prev-slot CH-bytes) mg b-h4-in 0 CH-bytes)
                              (let* ((rc0 (gpu-prog-begin-wave! mg tok1-s32 1 0 #f))
                                     (tkt (if (= rc0 0) (graph-tape-submit-range! mg-tenc 0 mg-nops 1 np0 0 dakb) -1))
                                     (rc1 (if (>= tkt 0) (gpu-prog-wait-ticket! mg tkt) -1))
                                     (_rl (gpu-prog-release-tickets! mg))
                                     (rc2 (if (= rc1 0) (gpu-prog-end-wave! mg 1 0 1 out1-s32 st4) -1)))
                                (if (= rc2 0) 1 0)))
                            0)))
                    (atomic-box-update! base-pos-box
                      (lambda (cur) (min (- max-seq-len 2) (+ cur keep bonus))))
                    (atomic-box-set! last-slot-box (max 0 last-slot))
                    (when (and sl-st (pair? rest) (pair? (car rest)))
                      (emmu-mtp-lineage-commit! sl-st keep (car rest))
                      (sync-sl! (car rest))))))
              ;; 2. reset-fn (accepts optional prompt-tokens list for EMMU-KV lineage shortlist seeding!)
              (lambda rest
                (gpu-prog-reset! mg)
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
              ;;    a non-MTP `B = 1` target step overwrites `main-b-h4[last-slot]` (`base-pos + 1 == main-pos`!).
              (lambda (cur-tok)
                (let* ((bp (atomic-box-ref base-pos-box))
                       (mp (gpu-prog-pos main-g))
                       (dr (atomic-box-ref last-drafted-box))
                       (ls (atomic-box-ref last-slot-box)))
                  (when (mtp-b1-presync-required? bp mp dr max-seq-len)
                    (s32vector-set! tok1-s32 0 cur-tok)
                    (gpu-prog-set-pos! mg bp)
                    (mg-copy-buf! main-g main-b-h4 (* ls CH-bytes) mg b-h4-in 0 CH-bytes)
                    (let* ((rc0 (gpu-prog-begin-wave! mg tok1-s32 1 0 #f))
                           (tkt (if (= rc0 0) (graph-tape-submit-range! mg-tenc 0 mg-nops 1 bp 0 (*mtp-draft-topk*)) -1))
                           (rc1 (if (>= tkt 0) (gpu-prog-wait-ticket! mg tkt) -1))
                           (_rl (gpu-prog-release-tickets! mg))
                           (rc2 (if (= rc1 0) (gpu-prog-end-wave! mg 1 0 1 out1-s32 st4) -1)))
                      (when (= rc2 0)
                        (gpu-prog-mark-mtp-warm! main-g #t)
                        (let ((np (min (- max-seq-len 2) (+ bp 1))))
                          (atomic-box-set! base-pos-box np)
                          (when sl-st
                            (set! (emmu-kv-shortlist-state-mtp-kv-pos sl-st) np))))))))
              ;; 7. rewind-fn: (target-base-pos target-last-slot) -> O(1) pure-attention blk.N KV rewind
              ;;    for Stage-C open-span boundary rewinds (`SMH-2b`, preserves `base-pos + 1 == main-pos`).
              (lambda (target-base-pos target-last-slot)
                (let ((bp (max 0 (min (- max-seq-len 2) target-base-pos))))
                  (gpu-prog-set-pos! mg bp)
                  (atomic-box-set! base-pos-box bp)
                  (when (>= target-last-slot 0)
                    (atomic-box-set! last-slot-box target-last-slot))
                  (atomic-box-set! last-drafted-box 0)
                  (when sl-st
                    (set! (emmu-kv-shortlist-state-mtp-kv-pos sl-st) bp)))))))))))))

(def (%compile-hc-hybrid-graph! proto store g max-seq-len)
  (let* ((mp          (.@ proto metadata-prefix))
         (k           (lambda (s) (string-append mp "." s)))
         (block-cnt   (mg-meta-u32 store (k "block_count") 41))
         (nextn       (mg-meta-u32 store (k "nextn_predict_layers") 0))
         (n-layers    (max 1 (- block-cnt nextn)))
         (H           (mg-meta-u32 store (k "embedding_length") 2048))
         (ns          (.@ proto hc-streams))
         (CH          (* ns H))
         (hc-lr       (mg-meta-u32 store (k "hyper_connection.low_rank") (.@ proto hc-low-rank)))
         (n-q         (mg-meta-u32 store (k "attention.head_count") 16))
         (n-kv        (mg-meta-u32 store (k "attention.head_count_kv") 2))
         (hd          (mg-meta-u32 store (k "attention.key_length") 256))
         (rot-dim     (mg-meta-u32 store (k "rope.dimension_count") 64))
         (rope-base   (mg-meta-f32 store (k "rope.freq_base") 10000000.0))
         (eps         (mg-meta-f32 store (k "attention.layer_norm_rms_epsilon") 1e-6))
         (n-experts   (mg-meta-u32 store (k "expert_count") 256))
         (top-k       (mg-meta-u32 store (k "expert_used_count") 8))
         (moe-ffn     (mg-meta-u32 store (k "expert_feed_forward_length") 512))
         (sh-ffn      (mg-meta-u32 store (k "expert_shared_feed_forward_length") 512))
         (ple-eos     (mg-meta-u32 store (k "ple.eos_token_id") 248046))
         (eos-id      (mg-meta-u32 store "tokenizer.ggml.eos_token_id" 248046))
         (rec-pat     (mg-meta-u64-vec store (k "attention.recurrent_layers") n-layers))
         (ple-mults   (mg-meta-u64-vec store (k "ple.layer_multipliers") 3))
         (ple-vsizes  (mg-meta-u64-vec store (k "ple.head_vocab_sizes") (.@ proto ple-heads)))
         (gdn-nk      (.@ proto gdn-nk))
         (gdn-nv      (.@ proto gdn-nv))
         (gdn-dk      (.@ proto gdn-dk))
         (ple-h       (.@ proto ple-heads))
         (ple-hd      (.@ proto ple-head-dim))
         (ple-dil     (.@ proto ple-dilation))
         (ple-tname   (.@ proto ple-tensor))
         (out-info    (mg-tensor-info store "output.weight"))
         (vocab-size  (if out-info (u64vector-ref out-info 2) 248320))
         (w-embd      (mg-bind-w! g "token_embd.weight"))
         (w-ohc-norm  (mg-bind-w! g "output_hc_norm.weight"))
         (w-ohc-down  (mg-bind-w! g "output_hc_down.weight"))
         (w-ohc-up    (mg-bind-w! g "output_hc_up.weight"))
         (w-output    (mg-bind-w! g "output.weight"))
         (n-lm-blks   (quotient (+ vocab-size 3) 4))
         (b-h4        (mg-alloc-scratch! g (* CH 4)))
         (b-hh        (mg-alloc-scratch! g (* CH 4)))
         (b-hc-act    (mg-alloc-scratch! g (* hc-lr 4)))
         (b-hc-alpha  (mg-alloc-scratch! g (* ns 4)))
         (b-x         (mg-alloc-scratch! g (* H 4)))
         (b-y         (mg-alloc-scratch! g (* H 4)))
         (b-ple-e     (mg-alloc-scratch! g (* H 4)))
         (b-ple-k     (mg-alloc-scratch! g (* CH 4)))
         (b-ple-v     (mg-alloc-scratch! g (* H 4)))
         (b-ple-hist  (mg-alloc-state!   g (* (+ (* 3 ple-dil) 1) CH 4)))
         (gdn-qkv-dim (* (+ (* 2 gdn-nk) (* 2 gdn-nv)) gdn-dk))
         (gdn-conv-ch (* (+ (* 2 gdn-nk) gdn-nv) gdn-dk))
         (gdn-v-dim   (* gdn-nv gdn-dk))
         (b-qkv-gate  (mg-alloc-scratch! g (* gdn-qkv-dim 4)))
         (b-ba        (mg-alloc-scratch! g (* 2 gdn-nv 4)))
         (b-gdn-y     (mg-alloc-scratch! g (* gdn-v-dim 4)))
         (b-qg        (mg-alloc-scratch! g (* 2 n-q hd 4)))
         (b-k         (mg-alloc-scratch! g (* n-kv hd 4)))
         (b-v         (mg-alloc-scratch! g (* n-kv hd 4)))
         (b-attn-out  (mg-alloc-scratch! g (* n-q hd 4)))
         (b-top-ids   (mg-alloc-scratch! g (* top-k 4)))
         (b-top-w     (mg-alloc-scratch! g (* top-k 4)))
         (b-sh-gate   (mg-alloc-scratch! g 16))
         (b-moe-act   (mg-alloc-scratch! g (* top-k moe-ffn 4)))
         (b-sh-act    (mg-alloc-scratch! g (* sh-ffn 4)))
         (b-logits    (mg-alloc-scratch! g (* vocab-size 4)))
         (b-blk-val   (mg-alloc-decode-scratch! g (* n-lm-blks 4)))
         (b-blk-idx   (mg-alloc-decode-scratch! g (* n-lm-blks 4)))
         (b-out-tok   (mg-alloc-scratch! g 16))
         (b-out-val   (mg-alloc-scratch! g 16))
         (ple-active?
           (and (.@ proto ple-enabled)
                (= (u64vector-length ple-mults) 3)
                (= (u64vector-length ple-vsizes) ple-h)
                (mg-has-tensor? store ple-tname)
                (let ((params (make-u64vector (+ 3 ple-h) 0)))
                  (do ((i 0 (+ i 1))) ((= i 3))     (u64vector-set! params i (u64vector-ref ple-mults i)))
                  (do ((i 0 (+ i 1))) ((= i ple-h)) (u64vector-set! params (+ 3 i) (u64vector-ref ple-vsizes i)))
                  (= 1 (mg-bind-ple! g ple-tname b-ple-e ple-h ple-hd ple-eos params))))))

    (mg-emit! g +mg-op-embed+ (list b-h4) (list w-embd) (list H ns) (list 1.0))

    (let lp ((l 0))
      (when (< l n-layers)
        (let* ((pfx      (string-append "blk." (number->string l) "."))
               (t        (lambda (suf) (string-append pfx suf)))
               (is-rec?  (if (< l (u64vector-length rec-pat))
                           (= 1 (u64vector-ref rec-pat l))
                           (mg-has-tensor? store (t "ssm_a"))))
               (has-ple? (and ple-active? (mg-has-tensor? store (t "ple_key.weight")))))
          (when has-ple?
            (mg-emit! g +mg-op-linear+ (list b-ple-e b-ple-k) (list (mg-bind-w! g (t "ple_key.weight"))) (list CH H 0))
            (mg-emit! g +mg-op-linear+ (list b-ple-e b-ple-v) (list (mg-bind-w! g (t "ple_value.weight"))) (list H H 0))
            (mg-emit! g +mg-op-ple-gate-conv+ (list b-h4 b-ple-k b-ple-v b-ple-hist)
                      (list (mg-bind-w! g (t "ple_norm_query.weight"))
                            (mg-bind-w! g (t "ple_norm_key.weight"))
                            (mg-bind-w! g (t "ple_norm_conv.weight"))
                            (mg-bind-w! g (t "ple_conv1d.weight")))
                      (list H ns ple-dil) (list eps)))
          (%emit-hc-pre! g (mg-bind-w! g (t "hc_attn_norm.weight"))
                           (mg-bind-w! g (t "hc_attn_down_inject.weight"))
                           (mg-bind-w! g (t "hc_attn_up.weight"))
                           b-h4 b-hh b-hc-act b-hc-alpha b-x H ns hc-lr #t eps)
          (if is-rec?
            (let ((b-gdn-S    (mg-alloc-state! g (* gdn-nv gdn-dk gdn-dk 4)))
                  (b-gdn-conv (mg-alloc-state! g (* gdn-conv-ch 4 4))))
              (mg-emit! g +mg-op-linear+ (list b-x b-qkv-gate) (list (mg-bind-w! g (t "attn_qkv_gate.weight"))) (list gdn-qkv-dim H 0))
              (mg-emit! g +mg-op-linear+ (list b-x b-ba)       (list (mg-bind-w! g (t "ssm_beta_alpha.weight"))) (list (* 2 gdn-nv) H 0))
              (mg-emit! g +mg-op-gdn-conv-silu+ (list b-qkv-gate b-gdn-conv) (list (mg-bind-w! g (t "ssm_conv1d.weight"))) (list gdn-conv-ch))
              (mg-emit! g +mg-op-gdn-l2norm-qk+ (list b-qkv-gate) '() (list gdn-nk gdn-dk) (list eps))
              (mg-emit! g +mg-op-gdn-recurrence+ (list b-qkv-gate b-ba b-gdn-S b-gdn-y)
                        (list (mg-bind-w! g (t "ssm_a"))
                              (mg-bind-w! g (t "ssm_dt.bias"))
                              (mg-bind-w! g (t "ssm_norm.weight")))
                        (list gdn-nk gdn-nv gdn-dk 0) (list eps))
              (mg-emit! g +mg-op-linear+ (list b-gdn-y b-y) (list (mg-bind-w! g (t "ssm_out.weight"))) (list H gdn-v-dim 0)))
            (let* ((qd   (* n-q hd))
                   (kvd  (* n-kv hd))
                   (kv-k (mg-alloc-kv! g (* max-seq-len kvd 2)))
                   (kv-v (mg-alloc-kv! g (* max-seq-len kvd 2))))
              (mg-emit! g +mg-op-linear+ (list b-x b-qg) (list (mg-bind-w! g (t "attn_q.weight"))) (list (* 2 qd) H 0))
              (mg-emit! g +mg-op-linear+ (list b-x b-k)  (list (mg-bind-w! g (t "attn_k.weight"))) (list kvd H 0))
              (mg-emit! g +mg-op-linear+ (list b-x b-v)  (list (mg-bind-w! g (t "attn_v.weight"))) (list kvd H 0))
              (mg-emit! g +mg-op-qkv-prep+ (list b-qg b-k b-v kv-k kv-v)
                        (list (mg-bind-w! g (t "attn_q_norm.weight"))
                              (mg-bind-w! g (t "attn_k_norm.weight"))
                              +mg-none-w+)
                        (list n-q n-kv hd rot-dim 0 21) (list rope-base eps))
              (mg-emit! g +mg-op-gqa-attn+ (list b-qg kv-k kv-v b-attn-out) '()
                        (list n-q n-kv hd 0 1) (list (/ 1.0 (sqrt (exact->inexact hd)))))
              (mg-emit! g +mg-op-linear+ (list b-attn-out b-y) (list (mg-bind-w! g (t "attn_output.weight"))) (list H qd 0))))
          (mg-emit! g +mg-op-hc-post-inject+ (list b-h4 b-y b-hc-alpha) '() (list H ns))

          (%emit-hc-pre! g (mg-bind-w! g (t "hc_ffn_norm.weight"))
                           (mg-bind-w! g (t "hc_ffn_down_inject.weight"))
                           (mg-bind-w! g (t "hc_ffn_up.weight"))
                           b-h4 b-hh b-hc-act b-hc-alpha b-x H ns hc-lr #t eps)
          (mg-emit! g +mg-op-router-topk+ (list b-x b-top-ids b-top-w b-sh-gate)
                    (list (mg-bind-w! g (t "ffn_gate_inp.weight")) +mg-none-w+ +mg-none-w+
                          (mg-bind-w! g (t "ffn_gate_inp_shexp.weight")))
                    (list H n-experts top-k 4) (list eps))
          ;; When pre-wired hook is active, emit read-only `b-x -> b-sh-act` shared-expert
          ;; gate+up BEFORE `moe-gu` to activate `d-lo .. d-hi` GPU overlap on every layer (0-ULP exact).
          (let ((pw-ovl? (and (current-gpu-prog-bind-weight-hook) #t)))
            (when pw-ovl?
              (mg-emit! g +mg-op-glu-linear+ (list b-x b-sh-act)
                        (list (mg-bind-w! g (t "ffn_gate_shexp.weight")) (mg-bind-w! g (t "ffn_up_shexp.weight")))
                        (list sh-ffn H 1)))
            (mg-emit! g +mg-op-moe-gu+ (list b-x b-top-ids b-moe-act)
                      (list (mg-bind-w! g (t "ffn_gate_exps.weight")) (mg-bind-w! g (t "ffn_up_exps.weight")))
                      (list H moe-ffn top-k 1))
            (mg-emit! g +mg-op-moe-down-acc+ (list b-moe-act b-top-ids b-top-w b-y)
                      (list (mg-bind-w! g (t "ffn_down_exps.weight"))) (list H moe-ffn top-k))
            (unless pw-ovl?
              (mg-emit! g +mg-op-glu-linear+ (list b-x b-sh-act)
                        (list (mg-bind-w! g (t "ffn_gate_shexp.weight")) (mg-bind-w! g (t "ffn_up_shexp.weight")))
                        (list sh-ffn H 1)))
            (mg-emit! g +mg-op-shexp-down-add+ (list b-sh-act b-sh-gate b-y)
                      (list (mg-bind-w! g (t "ffn_down_shexp.weight"))) (list H sh-ffn)))
          (mg-emit! g +mg-op-hc-post-inject+ (list b-h4 b-y b-hc-alpha) '() (list H ns))
          (lp (+ l 1)))))

    (%emit-hc-pre! g w-ohc-norm w-ohc-down w-ohc-up b-h4 b-hh b-hc-act b-hc-alpha b-x H ns hc-lr #f eps)
    (mg-emit! g +mg-op-lm-head-argmax+ (list b-x b-logits b-blk-val b-blk-idx b-out-tok b-out-val)
              (list w-output) (list vocab-size H) (list 0.0))
    (mg-set-output! g b-logits b-out-tok b-out-val vocab-size)
    (let* ((all-eos     (cons eos-id (.@ proto eos-ids)))
           (main-has?   (and (> nextn 0)
                             (mg-has-tensor? store (string-append "blk." (number->string n-layers) ".nextn.eh_proj.weight"))))
           (sidecar-p   (and (not main-has?)
                             (let-values (((p _o _g _n) (gguf-mmap-store-tensor-span store "token_embd.weight")))
                               (and (string? p) (resolve-decoupled-mtp-sidecar-path p)))))
           (sidecar-ok? (and (string? sidecar-p) (host-storage-file-exists? sidecar-p)))
           (src-kind    (resolve-mtp-source-kind main-has? sidecar-ok?)))
      (when (and (fx> src-kind 0)
                 (let* ((pw?     (and (current-gpu-prog-bind-weight-hook) #t))
                        (ov-mb   (*mtp-shared-mmap-min-avail-mib*))
                        (min-mb  (cond
                                   ((and (fixnum? ov-mb) (fx>= ov-mb 256)) ov-mb)
                                   ((fx= src-kind 1) 256)
                                   (else (active-headroom-mtp-min-avail-mib)))))
                   (mtp-uma-compile-admissible?
                     pw?
                     (*mtp-force-compile-on-tight-uma*)
                     (if (and pw? (not (*mtp-force-compile-on-tight-uma*)))
                       (host-memory-telemetry-effective-avail-mib (host-os-detailed-memory-telemetry))
                       min-mb)
                     min-mb)))
        (let* ((own?  (fx= src-kind 1))
               (pw?   (and (current-gpu-prog-bind-weight-hook) #t))
               (mstor (if own? (gguf-mmap-store-open sidecar-p) store)))
          (when mstor
            (%compile-hc-mtp-graph! mstor g b-h4 n-layers max-seq-len
                                    H ns hc-lr n-q n-kv hd rot-dim rope-base eps
                                    n-experts top-k moe-ffn sh-ffn vocab-size all-eos own? pw?))))
      (values (mtl-graph-make-turn-encoder (.@ proto chat-template) (.@ proto template-tokens) 0)
              all-eos
              (and (.@ proto spm-clean) mg-clean-spm-bytes)))))

(def (%compile-standard-graph! proto store g max-seq-len)
  (let* ((mp          (.@ proto metadata-prefix))
         (k           (lambda (s) (string-append mp "." s)))
         (swa-mode?   (string=? (.@ proto attention-mode) "swa-global"))
         (gdn-mode?   (string=? (.@ proto attention-mode) "hybrid-gdn-qsa"))
         (par-moe?    (string=? (.@ proto ffn-mode) "parallel-dense-moe-geglu"))
         (n-layers    (mg-meta-u32 store (k "block_count") 28))
         (H           (mg-meta-u32 store (k "embedding_length") 2560))
         (dense-ffn   (mg-meta-u32 store (k "feed_forward_length") 9728))
         (moe-ffn     (mg-meta-u32 store (k "expert_feed_forward_length") 704))
         (n-experts   (mg-meta-u32 store (k "expert_count") 0))
         (top-k       (mg-meta-u32 store (k "expert_used_count") 8))
         (n-q         (mg-meta-u32 store (k "attention.head_count") 16))
         (n-kv-def    (mg-meta-u32 store (k "attention.head_count_kv") 8))
         (swa-win     (mg-meta-u32 store (k "attention.sliding_window") 1024))
         (hd-global   (mg-meta-u32 store (k "attention.key_length") (quotient H n-q)))
         (hd-swa      (if swa-mode? (mg-meta-u32 store (k "attention.key_length_swa") 256) hd-global))
         (rot-dim-def (mg-meta-u32 store (k "rope.dimension_count") hd-global))
         (rope-glob   (mg-meta-f32 store (k "rope.freq_base") 1000000.0))
         (rope-swa    (mg-meta-f32 store (k "rope.freq_base_swa") 10000.0))
         (eps         (mg-meta-f32 store (k "attention.layer_norm_rms_epsilon") 1e-6))
         (softcap     (mg-meta-f32 store (k "final_logit_softcapping") (.@ proto default-softcap)))
         (bos-id      (mg-meta-u32 store "tokenizer.ggml.bos_token_id" 2))
         (eos-id      (mg-meta-u32 store "tokenizer.ggml.eos_token_id" 1))
         (gdn-nk      (if gdn-mode? (mg-meta-u32 store (k "ssm.group_count") (.@ proto gdn-nk)) 0))
         (gdn-nv      (if gdn-mode? (mg-meta-u32 store (k "ssm.head_count")  (.@ proto gdn-nv)) 0))
         (gdn-dk      (if gdn-mode? (mg-meta-u32 store (k "ssm.head_k_dim")  (.@ proto gdn-dk)) 0))
         (gdn-conv-ch (* (+ (* 2 gdn-nk) gdn-nv) gdn-dk))
         (gdn-v-dim   (* gdn-nv gdn-dk))
         (gdn-qkv-dim (+ gdn-conv-ch gdn-v-dim))
         (swa-pat     (if swa-mode? (mg-meta-u64-vec store (k "attention.sliding_window_pattern") n-layers) (make-u64vector 0)))
         (kv-pat      (mg-meta-u64-vec store (k "attention.head_count_kv") n-layers))
         (emb-info    (mg-tensor-info store "token_embd.weight"))
         (vocab-size  (if emb-info (u64vector-ref emb-info 2) 151936))
         (w-embd      (mg-bind-w! g "token_embd.weight"))
         (w-out-norm  (mg-bind-w! g "output_norm.weight"))
         (w-output    (if (.@ proto tie-lm-head) w-embd
                        (let ((w (mg-bind-w-opt! g "output.weight"))) (if (>= w 0) w w-embd))))
         (w-rfreqs    (mg-bind-w-opt! g "rope_freqs.weight"))
         (emb-scale   (if (string=? (.@ proto embed-scale-mode) "sqrt-h") (sqrt (exact->inexact H)) 1.0))
         (max-hd      (max hd-global hd-swa))
         (max-q-dim   (* n-q max-hd))
         (max-kv-dim  (max (* (max n-kv-def 8) hd-swa) (* (max n-kv-def 2) hd-global)))
         (n-lm-blks   (quotient (+ vocab-size 3) 4))
         (b-x         (mg-alloc-scratch! g (* H 4)))
         (b-h         (mg-alloc-scratch! g (* H 4)))
         (b-q         (mg-alloc-scratch! g (* (if gdn-mode? 2 1) max-q-dim 4)))
         (b-k         (mg-alloc-scratch! g (* max-kv-dim 4)))
         (b-v         (mg-alloc-scratch! g (* max-kv-dim 4)))
         (b-attn-out  (mg-alloc-scratch! g (* max-q-dim 4)))
         (b-o         (mg-alloc-scratch! g (* H 4)))
         (b-qkv       (if gdn-mode? (mg-alloc-scratch! g (* gdn-conv-ch 4)) +mg-none-buf+))
         (b-gate      (if gdn-mode? (mg-alloc-scratch! g (* gdn-v-dim 4))   +mg-none-buf+))
         (b-qkv-gate  (if gdn-mode? (mg-alloc-scratch! g (* gdn-qkv-dim 4)) +mg-none-buf+))
         (b-beta      (if gdn-mode? (mg-alloc-scratch! g (* gdn-nv 4))      +mg-none-buf+))
         (b-alpha     (if gdn-mode? (mg-alloc-scratch! g (* gdn-nv 4))      +mg-none-buf+))
         (b-ba        (if gdn-mode? (mg-alloc-scratch! g (* 2 gdn-nv 4))    +mg-none-buf+))
         (b-gdn-y     (if gdn-mode? (mg-alloc-scratch! g (* gdn-v-dim 4))   +mg-none-buf+))
         (b-ff-act    (mg-alloc-scratch! g (* dense-ffn 4)))
         (b-yd        (if par-moe? (mg-alloc-scratch! g (* H 4)) +mg-none-buf+))
         (b-yd-norm   (if par-moe? (mg-alloc-scratch! g (* H 4)) +mg-none-buf+))
         (b-hm        (if par-moe? (mg-alloc-scratch! g (* H 4)) +mg-none-buf+))
         (b-top-ids   (if par-moe? (mg-alloc-scratch! g (* top-k 4)) +mg-none-buf+))
         (b-top-w     (if par-moe? (mg-alloc-scratch! g (* top-k 4)) +mg-none-buf+))
         (b-moe-act   (if par-moe? (mg-alloc-scratch! g (* top-k moe-ffn 4)) +mg-none-buf+))
         (b-ym        (if par-moe? (mg-alloc-scratch! g (* H 4)) +mg-none-buf+))
         (b-ym-norm   (if par-moe? (mg-alloc-scratch! g (* H 4)) +mg-none-buf+))
         (b-logits    (mg-alloc-scratch! g (* vocab-size 4)))
         (b-blk-val   (mg-alloc-decode-scratch! g (* n-lm-blks 4)))
         (b-blk-idx   (mg-alloc-decode-scratch! g (* n-lm-blks 4)))
         (b-out-tok   (mg-alloc-scratch! g 16))
         (b-out-val   (mg-alloc-scratch! g 16))
         (b-epi-score (mg-alloc-scratch! g 4))
         (max-blks    (quotient (+ max-seq-len 31) 32)))

    (mg-emit! g +mg-op-embed+ (list b-x) (list w-embd) (list H 1) (list emb-scale))

    (let lp ((l 0))
      (when (< l n-layers)
        (let* ((pfx     (string-append "blk." (number->string l) "."))
               (t       (lambda (suf) (string-append pfx suf)))
               (is-rec? (and gdn-mode? (mg-has-tensor? store (t "ssm_a"))))
               (w-pan   (mg-bind-w-opt! g (t "post_attention_norm.weight"))))
          ;; Attention / Gated DeltaNet
          (mg-emit! g +mg-op-rmsnorm+ (list b-x b-h) (list (mg-bind-w! g (t "attn_norm.weight"))) (list H) (list eps))
          (if is-rec?
            (let ((b-gdn-S    (mg-alloc-state! g (* gdn-nv gdn-dk gdn-dk 4)))
                  (b-gdn-conv (mg-alloc-state! g (* gdn-conv-ch 4 4))))
              (if (mg-has-tensor? store (t "attn_qkv_gate.weight"))
                (mg-emit! g +mg-op-linear+ (list b-h b-qkv-gate) (list (mg-bind-w! g (t "attn_qkv_gate.weight"))) (list gdn-qkv-dim H 0))
                (begin
                  (mg-emit! g +mg-op-linear+ (list b-h b-qkv)  (list (mg-bind-w! g (t "attn_qkv.weight")))  (list gdn-conv-ch H 0))
                  (mg-emit! g +mg-op-linear+ (list b-h b-gate) (list (mg-bind-w! g (t "attn_gate.weight"))) (list gdn-v-dim H 0))
                  (mg-emit! g +mg-op-broadcast-concat+ (list b-qkv b-gate b-qkv-gate) '() (list gdn-conv-ch gdn-v-dim 2))))
              (if (mg-has-tensor? store (t "ssm_beta_alpha.weight"))
                (mg-emit! g +mg-op-linear+ (list b-h b-ba) (list (mg-bind-w! g (t "ssm_beta_alpha.weight"))) (list (* 2 gdn-nv) H 0))
                (begin
                  (mg-emit! g +mg-op-linear+ (list b-h b-beta)  (list (mg-bind-w! g (t "ssm_beta.weight")))  (list gdn-nv H 0))
                  (mg-emit! g +mg-op-linear+ (list b-h b-alpha) (list (mg-bind-w! g (t "ssm_alpha.weight"))) (list gdn-nv H 0))
                  (mg-emit! g +mg-op-broadcast-concat+ (list b-beta b-alpha b-ba) '() (list gdn-nv gdn-nv 2))))
              (mg-emit! g +mg-op-gdn-conv-silu+ (list b-qkv-gate b-gdn-conv) (list (mg-bind-w! g (t "ssm_conv1d.weight"))) (list gdn-conv-ch))
              (mg-emit! g +mg-op-gdn-l2norm-qk+ (list b-qkv-gate) '() (list gdn-nk gdn-dk) (list eps))
              (mg-emit! g +mg-op-gdn-recurrence+ (list b-qkv-gate b-ba b-gdn-S b-gdn-y)
                        (list (mg-bind-w! g (t "ssm_a"))
                              (mg-bind-w! g (t "ssm_dt.bias"))
                              (mg-bind-w! g (t "ssm_norm.weight")))
                        (list gdn-nk gdn-nv gdn-dk 1) (list eps))
              (mg-emit! g +mg-op-linear+ (list b-gdn-y b-o) (list (mg-bind-w! g (t "ssm_out.weight"))) (list H gdn-v-dim 0)))
            (let* ((is-swa? (and swa-mode?
                                 (if (< l (u64vector-length swa-pat))
                                   (= 1 (u64vector-ref swa-pat l))
                                   (mg-has-tensor? store (t "attn_v.weight")))))
                   (hd      (if is-swa? hd-swa hd-global))
                   (rdim    (if swa-mode? hd rot-dim-def))
                   (n-kv    (if (< l (u64vector-length kv-pat))
                              (u64vector-ref kv-pat l)
                              (if swa-mode? (if is-swa? 8 2) n-kv-def)))
                   (kv-ring (if is-swa? (+ swa-win 2048) 0)) ;; anti-aliasing slack >= B_max=2048
                   (kv-cap  (if is-swa? kv-ring max-seq-len))
                   (q-dim   (* n-q hd))
                   (kv-dim  (* n-kv hd))
                   (q-info  (mg-tensor-info store (t "attn_q.weight")))
                   (gated-q? (and q-info (= (u64vector-ref q-info 2) (* 2 q-dim))))
                   (has-v?  (mg-has-tensor? store (t "attn_v.weight")))
                   (use-rf? (and swa-mode? (not is-swa?) (>= w-rfreqs 0)))
                   (r-base  (if is-swa? rope-swa rope-glob))
                   (kv-k    (mg-alloc-kv! g (* kv-cap kv-dim 2)))
                   (kv-v    (mg-alloc-kv! g (* kv-cap kv-dim 2)))
                   (kv-s32  (if is-swa? kv-k (mg-alloc-state! g (* max-blks kv-dim 4))))
                   (w-qn    (mg-bind-w-opt! g (t "attn_q_norm.weight")))
                   (w-kn    (mg-bind-w-opt! g (t "attn_k_norm.weight")))
                   (has-qn? (and (>= w-qn 0) (>= w-kn 0)))
                   (qkv-flg (+ (if has-v? 1 0) (if swa-mode? 2 0) (if has-qn? 4 0) (if use-rf? 8 0) (if gated-q? 16 0)))
                   (attn-sc (if swa-mode? 1.0 (/ 1.0 (sqrt (exact->inexact hd))))))
              (mg-emit! g +mg-op-linear+ (list b-h b-q) (list (mg-bind-w! g (t "attn_q.weight"))) (list (if gated-q? (* 2 q-dim) q-dim) H 0))
              (mg-emit! g +mg-op-linear+ (list b-h b-k) (list (mg-bind-w! g (t "attn_k.weight"))) (list kv-dim H 0))
              (when has-v?
                (mg-emit! g +mg-op-linear+ (list b-h b-v) (list (mg-bind-w! g (t "attn_v.weight"))) (list kv-dim H 0)))
              (mg-emit! g +mg-op-qkv-prep+ (list b-q b-k b-v kv-k kv-v)
                        (list w-qn w-kn (if use-rf? w-rfreqs +mg-none-w+))
                        (list n-q n-kv hd rdim kv-ring qkv-flg) (list r-base eps))
              (mg-emit! g +mg-op-gqa-attn+ (list b-q kv-k kv-v b-attn-out kv-s32 b-epi-score) '()
                        (list n-q n-kv hd kv-ring (if gated-q? 1 0) (if is-swa? swa-win 0) (if is-swa? 0 max-blks)) (list attn-sc))
              (mg-emit! g +mg-op-linear+ (list b-attn-out b-o) (list (mg-bind-w! g (t "attn_output.weight"))) (list H q-dim 0))))
          (if (>= w-pan 0)
            (mg-emit! g +mg-op-rmsnorm-add+ (list b-o b-x) (list w-pan) (list H) (list eps))
            (mg-emit! g +mg-op-residual-add+ (list b-x b-o) '() (list H) (list 1.0)))
          ;; FFN
          (if par-moe?
            (if (current-gpu-prog-bind-weight-hook)
              ;; Law 31 Overlapped Parallel-FFN Order: emit Router Top-K + pre_ffw_norm_2
              ;; strictly before the independent Dense FFN branch (`b-x` is read-only across both!)
              ;; so GPU executes Dense FFN while Host reads `b-top-ids` and binds ONLY active slices.
              (begin
                (mg-emit! g +mg-op-router-topk+ (list b-x b-top-ids b-top-w +mg-none-buf+)
                          (list (mg-bind-w! g (t "ffn_gate_inp.weight")) (mg-bind-w! g (t "ffn_gate_inp.scale")) (mg-bind-w! g (t "ffn_down_exps.scale")) +mg-none-w+)
                          (list H n-experts top-k 3) (list eps))
                (mg-emit! g +mg-op-rmsnorm+ (list b-x b-hm) (list (mg-bind-w! g (t "pre_ffw_norm_2.weight"))) (list H) (list eps))
                (mg-emit! g +mg-op-rmsnorm+ (list b-x b-h) (list (mg-bind-w! g (t "ffn_norm.weight"))) (list H) (list eps))
                (mg-emit! g +mg-op-glu-linear+ (list b-h b-ff-act) (list (mg-bind-w! g (t "ffn_gate.weight")) (mg-bind-w! g (t "ffn_up.weight"))) (list dense-ffn H 0))
                (mg-emit! g +mg-op-linear+ (list b-ff-act b-yd) (list (mg-bind-w! g (t "ffn_down.weight"))) (list H dense-ffn 0))
                (mg-emit! g +mg-op-rmsnorm+ (list b-yd b-yd-norm) (list (mg-bind-w! g (t "post_ffw_norm_1.weight"))) (list H) (list eps))
                (mg-emit! g +mg-op-moe-gu+ (list b-hm b-top-ids b-moe-act) (list (mg-bind-w! g (t "ffn_gate_up_exps.weight")) +mg-none-w+) (list H moe-ffn top-k 0))
                (mg-emit! g +mg-op-moe-down-acc+ (list b-moe-act b-top-ids b-top-w b-ym) (list (mg-bind-w! g (t "ffn_down_exps.weight"))) (list H moe-ffn top-k))
                (mg-emit! g +mg-op-rmsnorm+ (list b-ym b-ym-norm) (list (mg-bind-w! g (t "post_ffw_norm_2.weight"))) (list H) (list eps))
                (mg-emit! g +mg-op-merge-norm-scale+ (list b-yd-norm b-ym-norm b-x)
                          (list (mg-bind-w! g (t "post_ffw_norm.weight")) (mg-bind-w-opt! g (t "layer_output_scale.weight"))) (list H) (list eps)))
              (begin
                (mg-emit! g +mg-op-rmsnorm+ (list b-x b-h) (list (mg-bind-w! g (t "ffn_norm.weight"))) (list H) (list eps))
                (mg-emit! g +mg-op-glu-linear+ (list b-h b-ff-act) (list (mg-bind-w! g (t "ffn_gate.weight")) (mg-bind-w! g (t "ffn_up.weight"))) (list dense-ffn H 0))
                (mg-emit! g +mg-op-linear+ (list b-ff-act b-yd) (list (mg-bind-w! g (t "ffn_down.weight"))) (list H dense-ffn 0))
                (mg-emit! g +mg-op-rmsnorm+ (list b-yd b-yd-norm) (list (mg-bind-w! g (t "post_ffw_norm_1.weight"))) (list H) (list eps))
                (mg-emit! g +mg-op-router-topk+ (list b-x b-top-ids b-top-w +mg-none-buf+)
                          (list (mg-bind-w! g (t "ffn_gate_inp.weight")) (mg-bind-w! g (t "ffn_gate_inp.scale")) (mg-bind-w! g (t "ffn_down_exps.scale")) +mg-none-w+)
                          (list H n-experts top-k 3) (list eps))
                (mg-emit! g +mg-op-rmsnorm+ (list b-x b-hm) (list (mg-bind-w! g (t "pre_ffw_norm_2.weight"))) (list H) (list eps))
                (mg-emit! g +mg-op-moe-gu+ (list b-hm b-top-ids b-moe-act) (list (mg-bind-w! g (t "ffn_gate_up_exps.weight")) +mg-none-w+) (list H moe-ffn top-k 0))
                (mg-emit! g +mg-op-moe-down-acc+ (list b-moe-act b-top-ids b-top-w b-ym) (list (mg-bind-w! g (t "ffn_down_exps.weight"))) (list H moe-ffn top-k))
                (mg-emit! g +mg-op-rmsnorm+ (list b-ym b-ym-norm) (list (mg-bind-w! g (t "post_ffw_norm_2.weight"))) (list H) (list eps))
                (mg-emit! g +mg-op-merge-norm-scale+ (list b-yd-norm b-ym-norm b-x)
                          (list (mg-bind-w! g (t "post_ffw_norm.weight")) (mg-bind-w-opt! g (t "layer_output_scale.weight"))) (list H) (list eps))))
            (begin
              (mg-emit! g +mg-op-rmsnorm+ (list b-x b-h) (list (mg-bind-w! g (t "ffn_norm.weight"))) (list H) (list eps))
              (mg-emit! g +mg-op-glu-linear+ (list b-h b-ff-act) (list (mg-bind-w! g (t "ffn_gate.weight")) (mg-bind-w! g (t "ffn_up.weight"))) (list dense-ffn H 1))
              (mg-emit! g +mg-op-linear+ (list b-ff-act b-o) (list (mg-bind-w! g (t "ffn_down.weight"))) (list H dense-ffn 0))
              (mg-emit! g +mg-op-residual-add+ (list b-x b-o) '() (list H) (list 1.0))))
          (lp (+ l 1)))))
    (mg-emit! g +mg-op-rmsnorm+ (list b-x b-h) (list w-out-norm) (list H) (list eps))
    (mg-emit! g +mg-op-lm-head-argmax+ (list b-h b-logits b-blk-val b-blk-idx b-out-tok b-out-val) (list w-output) (list vocab-size H) (list softcap))
    (mg-set-output! g b-logits b-out-tok b-out-val vocab-size)
    (values (mtl-graph-make-turn-encoder (.@ proto chat-template) (.@ proto template-tokens) bos-id)
            (cons eos-id (.@ proto eos-ids))
            (and (.@ proto spm-clean) mg-clean-spm-bytes))))

(def (compile-model-proto->builder proto)
  (validate ModelGraphContract proto)
  (let ((res-mode (.@ proto residual-mode)))
    (lambda (store g max-seq-len)
      (if (string=? res-mode "hc-4stream")
        (%compile-hc-hybrid-graph! proto store g max-seq-len)
        (%compile-standard-graph! proto store g max-seq-len)))))

(def (register-model-proto! proto)
  (validate ModelGraphContract proto)
  (register-model-arch! (.@ proto arch) (compile-model-proto->builder proto))
  proto)

(def (register-model-json-file! json-path (base-proto ModelGraphBase.) (dir "."))
  (register-model-proto! (.+ base-proto (json-proto-at ModelGraphContract json-path dir))))
