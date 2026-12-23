;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Runtime GPU/Safetensors Actuator & Compatibility Facade for Pure Tier-1
;;; `Std.Decoding` DFlash Tree Builder (`runtime/epistemic-collapse/dflash-tree-builder.ss`).
;;;
;;; All pure hardware-blind DFlash tree-building, Fréchet survival, decoupled
;;; calibration, quantum dark-slot filling, hybrid aux grafting, and spine-tip
;;; extension algorithms live in `:tao3k/kontinuum/std/decoding/features/dflash/tree-builder`.
;;; This runtime module retains ONLY GPU buffer allocation, Q4_0_GPU weight
;;; packing, and synthetic `.safetensors` fixture construction.

(import (only-in :std/encoding/json json->string)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u32s->u8v-le pack-gpu-dispatch-256b!)
        (prefix-in :tao3k/kontinuum/std/decoding/features/dflash/tree-builder dft.)
        :tao3k/kontinuum/runtime/wavefront/device-program
        "eagle-keg3-codec.ss"
        "eagle-safetensors-loader.ss")

(export
  dflash-rejected-draft-commits-buffer?
  dflash-pre-draft-entropy-admissible?
  shannon-dflash-adaptive-pre-draft-gate-mbits
  shannon-dflash-adaptive-pre-draft-admissible?
  shannon-dflash-dual-regime-warm-prime-complete?
  dflash-next-emp-p-ewma
  dflash-right-censored-emp-p
  dflash-marginal-obs-ms
  dflash-veto-next-emp-p
  dflash-canary-cooldown-cap
  dflash-entropy-drop-wakeup?
  dflash-linear-cal-el
  dflash-width-admissible?
  dflash-sunk-cost-width-admissible?
  dflash-single-authority-admissible?
  dflash-calibrated-diffusion-el
  dflash-telescoping-calibrated-el
  dflash-update-diffusion-cal-q16
  dflash-update-right-censored-cal-q16
  dflash-cert-stratified-tau-select
  dflash-cert-stratified-tau-update!
  dflash-cert-stratified-tau-update
  dflash-monotone-tau-triple
  dflash-monotone-tau-quad
  dflash-adaptive-max-forks
  dflash-adaptive-fork-prob-floor
  dflash-moe-aware-max-forks
  dflash-moe-aware-fork-prob-floor
  dflash-quantum-ceiling
  dflash-exact-tile-quantum-ceiling
  dflash-adaptive-quantum-ratio-bps
  dflash-adaptive-quantum-ratio-bps-v2
  dflash-quantum-fill-width
  dflash-tier-aware-quantum-fill-width
  dflash-select-entropy-gated-span
  +dflash-frechet-cal-q16-max+
  +dflash-cal-b2-q16-init+
  +dflash-cal-b2-q16-max+
  dflash-effective-cal-q16-cap
  dflash-width-aware-cal-q16-cap
  dflash-decoupled-cal-select
  dflash-update-decoupled-b2-cal-q16
  dflash-update-decoupled-frechet-cal-q16
  dflash-frechet-coupled-step
  (rename: dft.tree-scratch dflash-tree-scratch)
  dflash-tree-scratch?
  make-dflash-tree-scratch
  dflash-tree-scratch-lim-cap
  dflash-tree-scratch-bd-cap
  dflash-tree-scratch-last-core-n
  dflash-tree-scratch-last-core-br
  dflash-tree-scratch-last-core-el
  create-dflash-tree-scratch
  dflash-tree-scratch-admissible?
  dflash-build-entropy-tree!
  dflash-hybrid-tree-target-cap
  dflash-graft-aux-branch!
  dflash-find-primary-spine-tip
  dflash-extend-spine-with-aux!
  dflash-build-synthetic-safetensors
  dflash-alloc-u8!
  dflash-alloc-f32v!
  dflash-pack-q4gpu-u8!
  dflash-upload-matrix!
  dflash-upload-concat!)

;; Thin compatibility facades delegating 1-to-1 to Tier-1 `Std.Decoding` DFlash SSOT.
(def dflash-select-entropy-gated-span               dft.select-entropy-gated-span)
(def dflash-rejected-draft-commits-buffer?          dft.rejected-draft-commits-buffer?)
(def dflash-pre-draft-entropy-admissible?           dft.pre-draft-entropy-admissible?)
(def shannon-dflash-adaptive-pre-draft-gate-mbits   dft.adaptive-pre-draft-gate-mbits)
(def shannon-dflash-adaptive-pre-draft-admissible?  dft.adaptive-pre-draft-admissible?)
(def shannon-dflash-dual-regime-warm-prime-complete? dft.dual-regime-warm-prime-complete?)
(def dflash-next-emp-p-ewma                         dft.next-emp-p-ewma)
(def dflash-right-censored-emp-p                    dft.right-censored-emp-p)
(def dflash-marginal-obs-ms                         dft.marginal-obs-ms)
(def dflash-veto-next-emp-p                         dft.veto-next-emp-p)
(def dflash-canary-cooldown-cap                     dft.canary-cooldown-cap)
(def dflash-entropy-drop-wakeup?                    dft.entropy-drop-wakeup?)
(def dflash-linear-cal-el                           dft.linear-cal-el)
(def dflash-width-admissible?                       dft.width-admissible?)
(def dflash-sunk-cost-width-admissible?             dft.sunk-cost-width-admissible?)
(def dflash-single-authority-admissible?            dft.single-authority-admissible?)
(def dflash-telescoping-calibrated-el               dft.telescoping-calibrated-el)
(def +dflash-frechet-cal-q16-max+                   dft.+frechet-cal-q16-max+)
(def +dflash-cal-b2-q16-init+                       dft.+cal-b2-q16-init+)
(def +dflash-cal-b2-q16-max+                        dft.+cal-b2-q16-max+)
(def dflash-effective-cal-q16-cap                   dft.effective-cal-q16-cap)
(def dflash-width-aware-cal-q16-cap                 dft.width-aware-cal-q16-cap)
(def dflash-decoupled-cal-select                    dft.decoupled-cal-select)
(def dflash-frechet-coupled-step                    dft.frechet-coupled-step)
(def dflash-calibrated-diffusion-el                 dft.calibrated-diffusion-el)
(def dflash-update-diffusion-cal-q16                dft.update-diffusion-cal-q16)
(def dflash-update-right-censored-cal-q16           dft.update-right-censored-cal-q16)
(def dflash-update-decoupled-b2-cal-q16             dft.update-decoupled-b2-cal-q16)
(def dflash-update-decoupled-frechet-cal-q16        dft.update-decoupled-frechet-cal-q16)
(def dflash-cert-stratified-tau-select              dft.cert-stratified-tau-select)
(def dflash-cert-stratified-tau-update!             dft.cert-stratified-tau-update!)
(def dflash-cert-stratified-tau-update              dft.cert-stratified-tau-update)
(def dflash-monotone-tau-triple                     dft.monotone-tau-triple)
(def dflash-monotone-tau-quad                       dft.monotone-tau-quad)
(def dflash-adaptive-max-forks                      dft.adaptive-max-forks)
(def dflash-adaptive-fork-prob-floor                dft.adaptive-fork-prob-floor)
(def dflash-moe-aware-max-forks                     dft.moe-aware-max-forks)
(def dflash-moe-aware-fork-prob-floor               dft.moe-aware-fork-prob-floor)
(def dflash-quantum-ceiling                         dft.quantum-ceiling)
(def dflash-exact-tile-quantum-ceiling              dft.exact-tile-quantum-ceiling)
(def dflash-adaptive-quantum-ratio-bps              dft.adaptive-quantum-ratio-bps)
(def dflash-adaptive-quantum-ratio-bps-v2           dft.adaptive-quantum-ratio-bps-v2)
(def dflash-quantum-fill-width                      dft.quantum-fill-width)
(def dflash-tier-aware-quantum-fill-width           dft.tier-aware-quantum-fill-width)
(def dflash-tree-scratch?                           dft.tree-scratch?)
(def make-dflash-tree-scratch                       dft.make-tree-scratch)
(def dflash-tree-scratch-lim-cap                    dft.tree-scratch-lim-cap)
(def dflash-tree-scratch-bd-cap                     dft.tree-scratch-bd-cap)
(def dflash-tree-scratch-last-core-n                dft.tree-scratch-last-core-n)
(def dflash-tree-scratch-last-core-br               dft.tree-scratch-last-core-br)
(def dflash-tree-scratch-last-core-el               dft.tree-scratch-last-core-el)
(def create-dflash-tree-scratch                     dft.create-tree-scratch)
(def dflash-tree-scratch-admissible?                dft.tree-scratch-admissible?)
(def dflash-build-entropy-tree!                     dft.build-entropy-tree!)
(def dflash-hybrid-tree-target-cap                  dft.hybrid-tree-target-cap)
(def dflash-graft-aux-branch!                       dft.graft-aux-branch!)
(def dflash-find-primary-spine-tip                  dft.find-primary-spine-tip)
(def dflash-extend-spine-with-aux!                  dft.extend-spine-with-aux!)

;; ============================================================================
;; Runtime GPU Buffer / Q4_0_GPU Packing / Synthetic `.safetensors` Actuators
;; ============================================================================

;; Pure-Scheme synthetic `.safetensors` builder (`F16` weights) for zero-Python PBT & silicon harness.
;; Supports optional HuggingFace `model.` prefix and per-head `q_norm`/`k_norm` (`hd <= 256`).
(def (dflash-build-synthetic-safetensors (H : :fixnum) (I-d : :fixnum)
                                         (n-q : :fixnum) (n-kv : :fixnum) (hd : :fixnum)
                                         (n-layers : :fixnum := 1)
                                         qk-norm?: (qk-norm? : :boolean := #f)
                                         prefix:   (prefix : :string := "")) => :u8vector
  (let* ((qdim  (* n-q hd))
         (kvdim (* n-kv hd))
         (mk    (lambda (s) (string-append prefix s)))
         (specs (let lp ((l 0)
                         (acc (list (list (mk "fc.weight") (list H (* 3 H)))
                                    (list (mk "hidden_norm.weight") (list H))
                                    (list (mk "mask_embedding.weight") (list H))
                                    (list (mk "norm.weight") (list H)))))
                  (if (fx>= l n-layers)
                    (reverse acc)
                    (let* ((p  (string-append prefix "layers." (number->string l) "."))
                           (qk (if qk-norm?
                                 (list (list (string-append p "self_attn.k_norm.weight") (list hd))
                                       (list (string-append p "self_attn.q_norm.weight") (list hd)))
                                 '())))
                      (lp (fx+ l 1)
                          (append (list (list (string-append p "mlp.down_proj.weight") (list H I-d))
                                        (list (string-append p "mlp.up_proj.weight") (list I-d H))
                                        (list (string-append p "mlp.gate_proj.weight") (list I-d H))
                                        (list (string-append p "post_attention_layernorm.weight") (list H))
                                        (list (string-append p "self_attn.o_proj.weight") (list H qdim))
                                        (list (string-append p "self_attn.v_proj.weight") (list kvdim H))
                                        (list (string-append p "self_attn.k_proj.weight") (list kvdim H))
                                        (list (string-append p "self_attn.q_proj.weight") (list qdim H))
                                        (list (string-append p "input_layernorm.weight") (list H)))
                                  qk acc))))))
         (hdr-ht (make-hash-table))
         (cur    0))
    (for-each
      (lambda (sp)
        (let* ((nm  (car sp))
               (sh  (cadr sp))
               (nel (if (pair? (cdr sh)) (* (car sh) (cadr sh)) (car sh)))
               (nb  (* nel 2))
               (eh  (make-hash-table)))
          (hash-put! eh "dtype" "F16")
          (hash-put! eh "shape" sh)
          (hash-put! eh "data_offsets" (list cur (+ cur nb)))
          (hash-put! hdr-ht nm eh)
          (set! cur (+ cur nb))))
      specs)
    (let* ((jb   (string->bytes (json->string hdr-ht)))
           (jlen (u8vector-length jb))
           (out  (make-u8vector (+ 8 jlen cur) 0))
           (lo32 (u32s->u8v-le (list (bitwise-and jlen #xFFFFFFFF) (arithmetic-shift jlen -32)))))
      (subu8vector-move! lo32 0 8 out 0)
      (subu8vector-move! jb 0 jlen out 8)
      (let ((base (+ 8 jlen)))
        (hash-for-each
          (lambda (_nm eh)
            (when (fx= (length (hash-get eh "shape")) 1)
              (let* ((offs (hash-get eh "data_offsets"))
                     (a0   (+ base (car offs)))
                     (a1   (+ base (cadr offs))))
                (do ((p a0 (fx+ p 2))) ((fx>= p a1))
                  (u8vector-set! out p #x00)
                  (u8vector-set! out (fx+ p 1) #x3C)))))
          hdr-ht))
      out)))

(def (%df-cdiv (a : :fixnum) (b : :fixnum)) => :fixnum (fxquotient (fx+ a (fx- b 1)) b))
(def (%df-hdev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))

(def (dflash-alloc-u8! prog (u8 : :u8vector)) => :fixnum
  (let* ((nb  (u8vector-length u8))
         (bid (gpu-prog-alloc-raw-buf! prog (fxmax 16 nb) 0)))
    (when (and (fx>= bid 0) (fx> nb 0)) (gpu-prog-write-u8! prog bid 0 u8 nb))
    bid))

(def (dflash-alloc-f32v! prog (fv : :f32vector)) => :fixnum
  (let* ((n   (f32vector-length fv))
         (bid (gpu-prog-alloc-raw-buf! prog (fxmax 16 (fx* n 4)) 0)))
    (when (and (fx>= bid 0) (fx> n 0)) (gpu-prog-write-f32! prog bid 0 fv n))
    bid))

(def (%dflash-pack-q4gpu-one! prog (p-pack : :fixnum) (raw-bid : :fixnum) (buf : :u8vector)
                              (N : :fixnum) (K : :fixnum) (tape : :u8vector)) => :fixnum
  (let* ((nb   (u8vector-length buf))
         (nt32 (%df-cdiv N 32))
         (nk64 (fxquotient K 64))
         (gbid (gpu-prog-alloc-raw-buf! prog (* nt32 nk64 1152) 0)))
    (if (fx< gbid 0)
      -1
      (begin
        (gpu-prog-write-u8! prog raw-bid 0 buf nb)
        (pack-gpu-dispatch-256b! tape 0 +dev-disp-tg+ p-pack nt32 nk64 1 128 1 1
          `((0 ,(%df-hdev raw-bid)) (1 ,(%df-hdev gbid)))
          `((2 ,(u32s->u8v-le (list N))) (3 ,(u32s->u8v-le (list K)))))
        (let ((tk (gpu-prog-submit-tape! prog tape 1)))
          (when (fx>= tk 0) (gpu-prog-wait-ticket! prog tk))
          (gpu-prog-release-tickets! prog))
        gbid))))

(def (dflash-pack-q4gpu-u8! prog (buf : :u8vector) (rows : :fixnum) (cols : :fixnum)
                            (pack? : :boolean) (p-pack : :fixnum) (raw-bid : :fixnum) (tape : :u8vector)) => :fixnum
  (if (and pack? (fx>= raw-bid 0) (fx= (fxmodulo cols 64) 0))
    (%dflash-pack-q4gpu-one! prog p-pack raw-bid buf rows cols tape)
    (dflash-alloc-u8! prog buf)))

(def (dflash-upload-matrix! prog u8 ent (pack? : :boolean) (p-pack : :fixnum) (raw-bid : :fixnum) (tape : :u8vector)) => :fixnum
  (using (e ent :- safetensors-tensor-entry)
    (let* ((rows (:- (car e.shape) :fixnum))
           (cols (:- (cadr e.shape) :fixnum))
           (nb   (* rows (eagle-qrow-bytes cols +eagle-dt-q4-0+)))
           (buf  (make-u8vector nb 0)))
      (safetensors-quantize-matrix-q4! u8 ent buf 0)
      (if (and pack? (fx>= raw-bid 0) (fx= (fxmodulo cols 64) 0))
        (%dflash-pack-q4gpu-one! prog p-pack raw-bid buf rows cols tape)
        (dflash-alloc-u8! prog buf)))))

(def (dflash-upload-concat! prog u8 ents (pack? : :boolean) (p-pack : :fixnum) (raw-bid : :fixnum) (tape : :u8vector)) => :fixnum
  (let* ((rows (let lp ((xs ents) (acc 0))
                 (if (null? xs) acc
                   (lp (cdr xs) (+ acc (:- (car (safetensors-tensor-entry-shape (car xs))) :fixnum))))))
         (cols (:- (cadr (safetensors-tensor-entry-shape (car ents))) :fixnum))
         (tot  (* rows (eagle-qrow-bytes cols +eagle-dt-q4-0+)))
         (buf  (make-u8vector tot 0)))
    (let lp ((xs ents) (off 0))
      (when (pair? xs)
        (lp (cdr xs) (safetensors-quantize-matrix-q4! u8 (car xs) buf off))))
    (if (and pack? (fx>= raw-bid 0) (fx= (fxmodulo cols 64) 0))
      (%dflash-pack-q4gpu-one! prog p-pack raw-bid buf rows cols tape)
      (dflash-alloc-u8! prog buf))))
