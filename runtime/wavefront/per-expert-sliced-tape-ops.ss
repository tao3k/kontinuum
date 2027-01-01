;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Per-Expert Sliced MoE GGUF Probes, Routing-Run Sanitization & Micro-Wave
;;; Tape Packing Helpers (`runtime/wavefront/per-expert-sliced-tape-ops.ss`).
;;;
;;; Vyzo 26.02 pure helper module extracted from `per-expert-sliced-driver.ss`
;;; while keeping `per-expert-sliced-layer` and `per-expert-sliced-driver`
;;; structs strictly in-place for 100% `.o1` ABI parity.

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 pack-gpu-dispatch-256b! pack-gpu-blit-zero-256b!
                 pack-gpu-barrier-256b! tape-record-set-concurrent!)
        (only-in :tao3k/kontinuum/std/lease/host-uma-weight-profile
                 host-uma-probe-gguf-header-moe)
        "gguf-mmap-store.ss"
        "device-program.ss"
        "wavefront-dispatch-mop.ss")

(export
  +lazy-expert-wid-base+
  +ggml-type-q4-0+
  +ggml-type-q5-0+
  +ggml-type-q8-0+
  +ggml-type-q4-k+
  +max-prefill-pairs+
  current-per-expert-sliced-moe-mode
  current-per-expert-sliced-cap-per-layer
  %str-suffix?
  %ceil-div
  %h-dev
  %h-w
  gguf-header-requests-per-expert-sliced?
  gguf-store-supports-per-expert-sliced?
  per-expert-sliced-group-routing-runs
  per-expert-sliced-pack-microwave-tape!)

(declare (block) (standard-bindings) (extended-bindings))

(def +lazy-expert-wid-base+ #x01000000)
(def +ggml-type-q4-0+       2)
(def +ggml-type-q5-0+       6)
(def +ggml-type-q8-0+       8)
(def +ggml-type-q4-k+      12)
(def +max-prefill-pairs+    (* 2048 16))

;; Modes:
;;   'auto (default): enable per-expert sliced binding automatically on verified
;;                    fused-Q4_0 Sparse-MoE models (`ec > eu > 0`).
;;   #t / 'on:        force per-expert sliced binding on supported Sparse-MoE models.
;;   #f / 'off:       disable (monolithic packed baseline for A/B comparison).
(def current-per-expert-sliced-moe-mode      (make-parameter 'auto))
(def current-per-expert-sliced-cap-per-layer (make-parameter #f))

(def (%str-suffix? (s : :string) (suf : :string)) => :boolean
  (let ((n (string-length s)) (m (string-length suf)))
    (and (fx>= n m) (string=? (substring s (fx- n m) n) suf))))

(def (%ceil-div (a : :fixnum) (b : :fixnum)) => :fixnum
  (if (or (fx<= a 0) (fx<= b 0)) 0 (fxquotient (fx+ a (fx- b 1)) b)))

(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))
(def (%h-w   (wid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-weight+ wid))

;; Bounded `<= 64 KiB` pre-mmap header check (`ZERO` mmap, `ZERO` Metal alloc):
;; returns `#t` when sliced mode is active AND GGUF header declares a Sparse-MoE.
(def (gguf-header-requests-per-expert-sliced? (gguf-path : :string)) => :boolean
  (let ((mode (current-per-expert-sliced-moe-mode)))
    (if (or (not mode) (eq? mode 'off))
      #f
      (let-values (((_arch ec eu) (host-uma-probe-gguf-header-moe gguf-path)))
        (and (fx> ec 0) (fx> eu 0) (fx< eu ec))))))

;; Pre-Metal structural verification on opened `gguf-mmap-store` (`0 B` GPU alloc!):
;; confirms supported quantized `ffn_gate_up_exps.weight` + `ffn_down_exps.weight` on layer 0.
(def (gguf-store-supports-per-expert-sliced? store) => :boolean
  (if (not store)
    #f
    (let-values (((p-dn _o2 gt-dn nb-dn) (gguf-mmap-store-tensor-span store "blk.0.ffn_down_exps.weight")))
      (and (string? p-dn) (> nb-dn 0)
           (or (fx= gt-dn +ggml-type-q4-0+) (fx= gt-dn +ggml-type-q5-0+) (fx= gt-dn +ggml-type-q8-0+)
               (fx= gt-dn +ggml-type-q4-k+) (fx= gt-dn 13) (fx= gt-dn 14))
           (let-values (((p-gu _o1 gt-gu nb-gu) (gguf-mmap-store-tensor-span store "blk.0.ffn_gate_up_exps.weight")))
             (if (and (string? p-gu) (> nb-gu 0))
               (or (fx= gt-gu +ggml-type-q4-0+) (fx= gt-gu +ggml-type-q4-k+))
               (let-values (((p-g _og gt-g nb-g) (gguf-mmap-store-tensor-span store "blk.0.ffn_gate_exps.weight"))
                            ((p-u _ou gt-u nb-u) (gguf-mmap-store-tensor-span store "blk.0.ffn_up_exps.weight")))
                 (and (string? p-g) (string? p-u) (> nb-g 0) (> nb-u 0) (fx= gt-g gt-u)
                      (or (fx= gt-g +ggml-type-q4-0+) (fx= gt-g +ggml-type-q8-0+)
                          (fx= gt-g +ggml-type-q4-k+) (fx= gt-g 13) (fx= gt-g 23))))))))))

;; Pack one `B > 1` prefill micro-wave into `tape`:
;;   - When `concurrent-gu? = #t` and `n-runs >= 2`: emits ALL `n-runs` `p-gu` dispatches FIRST
;;     with `tape-record-set-concurrent!` (`MTLDispatchTypeConcurrent`, 0 inter-expert barriers
;;     because every `(b, k)` row in `h-ma` is strictly disjoint across experts!), followed by
;;     ONE explicit `pack-gpu-barrier-256b!` and deterministic ascending-order serial `p-dn` fold
;;     (`0-ULP` identical `h-ym` accumulation on shared tokens!).
;;   - Returns total record count written (`moe-nd`).
(def (per-expert-sliced-pack-microwave-tape!
       (tape : :u8vector) (wi : :fixnum) (runs-ord : :list)
       (gu-wids : :vector) (dn-wids : :vector)
       (p-gu : :fixnum) (p-dn : :fixnum) (gx-gu : :fixnum) (gx-dn : :fixnum)
       (B : :fixnum) (H : :fixnum) (ff-e : :fixnum) (K : :fixnum) (act : :fixnum)
       (h-hm : :fixnum) (h-ma : :fixnum) (h-tw : :fixnum) (h-ym : :fixnum) (pbuf : :fixnum)
       concurrent-gu?: (conc-gu? : :boolean := #t)) => :fixnum
  (let* ((n-runs (length runs-ord))
         (ri     0)
         (use-c? (and conc-gu? (fx>= n-runs 2))))
    (when (fx= wi 0)
      (pack-gpu-blit-zero-256b! tape 0 h-ym (fx* B H 4) 0)
      (set! ri 1))
    (if use-c?
      (begin
        ;; Phase 1: barrier-free concurrent `p-gu` fanout across disjoint `(b, k)` rows in `h-ma`
        (let lp ((xs runs-ord) (idx 0))
          (when (pair? xs)
            (let* ((rn  (car xs))
                   (st  (:- (vector-ref rn 1) :fixnum))
                   (cnt (:- (vector-ref rn 2) :fixnum)))
              (pack-gpu-dispatch-256b!
                tape ri +dev-disp-tg+ p-gu gx-gu cnt 1 64 1 1
                (list (list 0 (%h-w (:- (vector-ref gu-wids idx) :fixnum)))
                      (list 1 h-hm) (list 2 h-ma) (list 3 pbuf (fx* st 4)))
                (list (list 4 H) (list 5 ff-e) (list 6 K) (list 7 act)))
              (tape-record-set-concurrent! tape ri #t)
              (set! ri (fx+ ri 1))
              (lp (cdr xs) (fx+ idx 1)))))
        ;; Phase 2: single explicit barrier before deterministic serial `p-dn` fold into `h-ym`
        (pack-gpu-barrier-256b! tape ri)
        (set! ri (fx+ ri 1))
        ;; Phase 3: ascending `runs-ord` serial `p-dn` fold (`0-ULP` FP32 order preservation)
        (let lp ((xs runs-ord) (idx 0))
          (when (pair? xs)
            (let* ((rn  (car xs))
                   (st  (:- (vector-ref rn 1) :fixnum))
                   (cnt (:- (vector-ref rn 2) :fixnum)))
              (pack-gpu-dispatch-256b!
                tape ri +dev-disp-tg+ p-dn gx-dn cnt 1 32 1 1
                (list (list 0 (%h-w (:- (vector-ref dn-wids idx) :fixnum)))
                      (list 1 h-ma) (list 2 h-tw) (list 3 h-ym) (list 4 pbuf (fx* st 4)))
                (list (list 5 H) (list 6 ff-e) (list 7 K) (list 8 1)))
              (set! ri (fx+ ri 1))
              (lp (cdr xs) (fx+ idx 1))))))
      (let lp ((xs runs-ord) (idx 0))
        (when (pair? xs)
          (let* ((rn  (car xs))
                 (st  (:- (vector-ref rn 1) :fixnum))
                 (cnt (:- (vector-ref rn 2) :fixnum)))
            (pack-gpu-dispatch-256b!
              tape ri +dev-disp-tg+ p-gu gx-gu cnt 1 64 1 1
              (list (list 0 (%h-w (:- (vector-ref gu-wids idx) :fixnum)))
                    (list 1 h-hm) (list 2 h-ma) (list 3 pbuf (fx* st 4)))
              (list (list 4 H) (list 5 ff-e) (list 6 K) (list 7 act)))
            (set! ri (fx+ ri 1))
            (pack-gpu-dispatch-256b!
              tape ri +dev-disp-tg+ p-dn gx-dn cnt 1 32 1 1
              (list (list 0 (%h-w (:- (vector-ref dn-wids idx) :fixnum)))
                    (list 1 h-ma) (list 2 h-tw) (list 3 h-ym) (list 4 pbuf (fx* st 4)))
              (list (list 5 H) (list 6 ff-e) (list 7 K) (list 8 1)))
            (set! ri (fx+ ri 1))
            (lp (cdr xs) (fx+ idx 1))))))
    ri))

;; Group `(b << 8) | k` pairs by expert ID via CLOS-MOP `SlicedMoeWavePolicy.`:
;; suppresses duplicate `(b, eid)` pairs so non-atomic `mg_moe_down_slice_q4_0` is WAW-free!
(def (per-expert-sliced-group-routing-runs
       (B : :fixnum) (K : :fixnum) (ids-u32 : :u32vector)
       policy: (pol SlicedMoeWavePolicy.))
  (wavefront-sanitize-moe-runs/fast pol B K ids-u32))
