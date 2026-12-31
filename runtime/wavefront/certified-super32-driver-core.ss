;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Certified Super32 GPU Library Discovery, Layer Topology Scanning, &
;;; Single-CB Tape Dispatch Emitters (`runtime/wavefront/certified-super32-driver-core.ss`).
;;;
;;; Extracted from `certified-super32-driver.ss` per Vyzo `26.02` modular style
;;; while preserving 100% struct, constant, and export binary ABI stability in the facade.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/super-block-certified-attn-ast
                 emit-gqa-certified-super32-f16-msl)
        "device-program.ss"
        "unified-wave-compiler.ss"
        "graph-dispatch-encoder.ss"
        "certified-envelope-sync.ss"
        "certified-mimo-splitk-plan.ss")

(export
  %certified-super32-resolve-psos-and-scan!
  %certified-super32-emit-b1-dispatches!
  %certified-super32-emit-batch-dispatches!)

(def (%h-dev (bid : :fixnum)) => :fixnum
  (bitwise-ior +dev-buf-device+ bid))

;; Compile & load Certified Super32 MSL library, resolve all 8 PSOs + stats buffer,
;; and scan global FP16 `+mg-op-gqa-attn+` ops (allocating per-layer envelope & anchor buffers).
;; Returns `(values penv p128 p256 p512 pgen pb128 pb256 pb512 sbid tot-layers has-rec? slots-vec max-hq max-d)`.
(def (%certified-super32-resolve-psos-and-scan!
       prog (lib-slot : :fixnum) (make-slot-fn : :procedure))
  (let* ((msl (emit-gqa-certified-super32-f16-msl))
         (rc  (gpu-prog-load-library! prog lib-slot msl 1)))
    (when (< rc 0)
      (error "certified-super32-bank-discover!: failed to compile certified Super32 library" rc))
    (let ((penv  (gpu-prog-resolve-pso! prog lib-slot "kont_gqa_certified_env_range_f16" -1 0 0 0 0))
          (p128  (gpu-prog-resolve-pso! prog lib-slot "kont_gqa_certified_super32_f16_d128" -1 0 0 0 0))
          (p256  (gpu-prog-resolve-pso! prog lib-slot "kont_gqa_certified_super32_f16_d256" -1 0 0 0 0))
          (p512  (gpu-prog-resolve-pso! prog lib-slot "kont_gqa_certified_super32_f16_d512" -1 0 0 0 0))
          (pgen  (gpu-prog-resolve-pso! prog lib-slot "kont_gqa_certified_super32_f16_generic" -1 0 0 0 0))
          (pb128 (gpu-prog-resolve-pso! prog lib-slot "kont_gqa_certified_super32_batch_f16_d128" -1 0 0 0 0))
          (pb256 (gpu-prog-resolve-pso! prog lib-slot "kont_gqa_certified_super32_batch_f16_d256" -1 0 0 0 0))
          (pb512 (gpu-prog-resolve-pso! prog lib-slot "kont_gqa_certified_super32_batch_f16_d512" -1 0 0 0 0))
          (sbid  (gpu-prog-alloc-raw-buf! prog 16 0)))
      (when (or (< penv 0) (< p128 0) (< p256 0) (< p512 0) (< pgen 0)
                (< pb128 0) (< pb256 0) (< pb512 0) (< sbid 0))
        (when (>= sbid 0) (gpu-prog-free-buf! prog sbid))
        (error "certified-super32-bank-discover!: failed to resolve PSOs or stats buffer"
               penv p128 p256 p512 pgen pb128 pb256 pb512 sbid))
      (let* ((nops (:- (gpu-prog-op-count prog) :fixnum))
             (bb   (gpu-program-buf-bytes prog))
             (meta (make-u32vector +gpu-op-meta-u32s+ 0))
             (tot-layers 0)
             (has-rec?   #f)
             (max-hq     1)
             (max-d      128)
             (slots-rev
               (let lp ((i 0) (lidx 0) (acc '()))
                 (if (fx>= i nops)
                   acc
                   (begin
                     (gpu-prog-read-op prog i meta)
                     (let ((kind (u32vector-ref meta 0)))
                       (cond
                         ((fx= kind +mg-op-gdn-recurrence+)
                          (set! tot-layers (fx+ tot-layers 1))
                          (set! has-rec? #t)
                          (lp (fx+ i 1) lidx acc))
                         ((fx= kind +mg-op-gqa-attn+)
                          (set! tot-layers (fx+ tot-layers 1))
                          (let* ((q-b    (u32vector-ref meta 1))
                                 (k-b    (u32vector-ref meta 2))
                                 (v-b    (u32vector-ref meta 3))
                                 (o-b    (u32vector-ref meta 4))
                                 (h-q    (u32vector-ref meta 25))
                                 (h-kv   (u32vector-ref meta 26))
                                 (d      (u32vector-ref meta 27))
                                 (raw-kc (u32vector-ref meta 28))
                                 (gatedq (u32vector-ref meta 29))
                                 (swa    (u32vector-ref meta 30))
                                 (sc32   (u32vector-ref meta 33))
                                 (scf32  (u32-bits->f32-exact sc32))
                                 (kbytes (if (and (vector? bb) (fx>= k-b 0) (fx< k-b (vector-length bb)))
                                           (:- (vector-ref bb k-b) :fixnum) 0))
                                 (kcap   (if (fx> raw-kc 0)
                                           raw-kc
                                           (if (and (fx> h-kv 0) (fx> d 0) (fx> kbytes 0))
                                             (fxquotient kbytes (fx* h-kv d 2))
                                             0)))
                                 (elems  (fx* kcap h-kv d))
                                 (f16?   (and (fx> elems 0) (fx= kbytes (fx* elems 2))))
                                 (cap-b  (fxmax 1 (fxquotient (fx+ kcap 31) 32)))
                                 (awords (fxmax 1 (fxquotient (fx+ cap-b 31) 32)))
                                 (env-sz (fx* h-kv cap-b d 2))
                                 ;; `+ h-kv * cap-b * 2` tail bytes for per-block FP16 L2 Crest Factor!
                                 (mx-sz  (fx+ env-sz (fx* h-kv cap-b 2)))
                                 (kv-bpb (fx* 32 h-kv d 4))
                                 (en-bpb (fx+ (fx* h-kv d 4) (fx* h-kv 2))))
                            (if (and f16? (fx= swa 0) (fx> h-q 0) (fx> h-kv 0)
                                     (fx> d 0) (fx<= d 512) (fx= (fxmodulo d 32) 0)
                                     (fx= (fxmodulo h-q h-kv) 0))
                              (let* ((mn-b (gpu-prog-alloc-raw-buf! prog env-sz 0))
                                     (mx-b (gpu-prog-alloc-raw-buf! prog mx-sz 0))
                                     ;; Packed `anchor_mask[0..aw)` + `exclude_mask[aw..2*aw)`
                                     (am-b (gpu-prog-alloc-raw-buf! prog (fx* awords 8) 0)))
                                (if (or (< mn-b 0) (< mx-b 0) (< am-b 0))
                                  (begin
                                    (when (>= mn-b 0) (gpu-prog-free-buf! prog mn-b))
                                    (when (>= mx-b 0) (gpu-prog-free-buf! prog mx-b))
                                    (when (>= am-b 0) (gpu-prog-free-buf! prog am-b))
                                    (lp (fx+ i 1) lidx acc))
                                  (begin
                                    (gpu-prog-write-u32! prog am-b 0 (make-u32vector (fx* awords 2) 0) (fx* awords 2))
                                    (set! max-hq (fxmax max-hq h-q))
                                    (set! max-d  (fxmax max-d d))
                                    (lp (fx+ i 1) (fx+ lidx 1)
                                        (cons (make-slot-fn
                                                lidx i q-b k-b v-b o-b mn-b mx-b am-b awords
                                                h-q h-kv d kcap cap-b swa sc32 scf32 gatedq kv-bpb en-bpb)
                                              acc)))))
                              (lp (fx+ i 1) lidx acc))))
                         (else
                          (lp (fx+ i 1) lidx acc))))))))
             (slots (list->vector (reverse slots-rev))))
        (values penv p128 p256 p512 pgen pb128 pb256 pb512 sbid tot-layers has-rec? slots max-hq max-d)))))

;; Emit B=1 linear Certified Super32 guarded tail-envelope + Split-K or single-dispatch attention.
;; Returns `1` (consumed op count).
(def (%certified-super32-emit-b1-dispatches!
       prog col emit-tg! (p-env : :fixnum) (pso : :fixnum) (tg-sz : :fixnum)
       splitk-bundle (stats-bid : :fixnum) (wc-bid : :fixnum)
       (seq-len : :fixnum) (sink-blks : :fixnum) (local-blks : :fixnum)
       (layer-idx : :fixnum) (h-q : :fixnum) (h-kv : :fixnum) (head-dim : :fixnum)
       (kv-cap : :fixnum) (cap-blocks : :fixnum) (gated-q : :fixnum)
       (gq-aw : :fixnum) (pack : :fixnum) (scale-u32 : :integer)
       (eps-m : :flonum) (z-alp : :flonum)
       (q-bid : :fixnum) (k-bid : :fixnum) (v-bid : :fixnum) (o-bid : :fixnum)
       (kmin-bid : :fixnum) (kmax-bid : :fixnum) (anchor-mask-bid : :fixnum)) => :fixnum
  (let ((b1 (emit-tg!
              p-env 1 h-kv 1 128 1 1
              `((0 ,(%h-dev k-bid))
                (1 ,(%h-dev kmin-bid))
                (2 ,(%h-dev kmax-bid))
                (3 ,(%h-dev wc-bid)))
              `((4 ,h-kv ,seq-len ,head-dim ,kv-cap)
                (5 0 ,cap-blocks #xFFFFFFFF 0)))))
    (when col
      (tape-patch-record-pos-plus-one! col (fx+ b1 180))))
  (let* ((hb-est (fxarithmetic-shift-right (fxmax 0 (fx- seq-len 1)) 5))
         (nm-est (fxmax 0 (fx- hb-est (fx+ sink-blks local-blks))))
         (sk-rc  (if (and (certified-mimo-splitk-bundle? splitk-bundle)
                          (certified-mimo-splitk-bundle-active-splitk?
                            (:- splitk-bundle certified-mimo-splitk-bundle)))
                   (certified-mimo-emit-layer!
                     (:- splitk-bundle certified-mimo-splitk-bundle) prog col emit-tg!
                     1 h-q h-kv head-dim kv-cap cap-blocks gated-q
                     gq-aw pack scale-u32 layer-idx eps-m z-alp nm-est
                     q-bid k-bid v-bid o-bid kmin-bid kmax-bid
                     anchor-mask-bid stats-bid wc-bid)
                   0)))
    (unless (fx> sk-rc 0)
      (let ((b2 (emit-tg!
                  pso h-q 1 1 tg-sz 1 1
                  `((0 ,(%h-dev q-bid))
                    (1 ,(%h-dev k-bid))
                    (2 ,(%h-dev v-bid))
                    (3 ,(%h-dev o-bid))
                    (4 ,(%h-dev kmin-bid))
                    (5 ,(%h-dev kmax-bid))
                    (6 ,(%h-dev anchor-mask-bid))
                    (7 ,(%h-dev stats-bid))
                    (8 ,(%h-dev wc-bid)))
                  `((9  ,h-q ,h-kv ,seq-len ,head-dim)
                    (10 0 ,cap-blocks ,gq-aw ,pack)
                    (11 ,scale-u32 ,layer-idx 0 ,kv-cap)))))
        (when col
          (tape-patch-record-pos-plus-one! col (fx+ b2 184)))))
    1))

;; Emit batched/tree/M-Cone (`B in [1..16]`) Certified Super32 attention.
(def (%certified-super32-emit-batch-dispatches!
       prog col emit-tg! (pb : :fixnum) (plan-bid : :fixnum)
       splitk-bundle (stats-bid : :fixnum) (wc-bid : :fixnum)
       (B : :fixnum) (active-pos0 : :fixnum) (sink-blks : :fixnum) (local-blks : :fixnum)
       (layer-idx : :fixnum) (h-q : :fixnum) (h-kv : :fixnum) (head-dim : :fixnum)
       (kv-cap : :fixnum) (cap-blocks : :fixnum) (gated-q : :fixnum)
       (gq-aw : :fixnum) (pack : :fixnum) (scale-u32 : :integer)
       (eps-m : :flonum) (z-alp : :flonum)
       (q-bid : :fixnum) (k-bid : :fixnum) (v-bid : :fixnum) (o-bid : :fixnum)
       (kmin-bid : :fixnum) (kmax-bid : :fixnum) (anchor-mask-bid : :fixnum)) => :fixnum
  (let* ((hb-est (fxarithmetic-shift-right (fxmax 0 active-pos0) 5))
         (nm-est (fxmax 0 (fx- hb-est (fx+ sink-blks local-blks))))
         (sk-rc  (if (and (certified-mimo-splitk-bundle? splitk-bundle)
                          (certified-mimo-splitk-bundle-active-splitk?
                            (:- splitk-bundle certified-mimo-splitk-bundle)))
                   (certified-mimo-emit-layer!
                     (:- splitk-bundle certified-mimo-splitk-bundle) prog col emit-tg!
                     B h-q h-kv head-dim kv-cap cap-blocks gated-q
                     gq-aw pack scale-u32 layer-idx eps-m z-alp nm-est
                     q-bid k-bid v-bid o-bid kmin-bid kmax-bid
                     anchor-mask-bid stats-bid wc-bid)
                   0)))
    (unless (fx> sk-rc 0)
      (let ((b2 (emit-tg!
                  pb h-q B 1 256 1 1
                  `((0 ,(%h-dev q-bid))
                    (1 ,(%h-dev k-bid))
                    (2 ,(%h-dev v-bid))
                    (3 ,(%h-dev o-bid))
                    (4 ,(%h-dev plan-bid))
                    (5 ,(%h-dev kmin-bid))
                    (6 ,(%h-dev kmax-bid))
                    (7 ,(%h-dev anchor-mask-bid))
                    (8 ,(%h-dev stats-bid))
                    (9 ,(%h-dev wc-bid)))
                  `((10 ,h-q ,h-kv ,head-dim ,cap-blocks)
                    (11 ,gq-aw ,pack ,kv-cap 0)
                    (12 ,scale-u32 ,layer-idx 0 0)))))
        (when col
          (tape-patch-record-batch-mul! col (fx+ b2 12) 1))))
    1))
