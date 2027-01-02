;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Full-Layer Resident Metal UMA Super-Block Command-Buffer Coalescer
;;; (`runtime/inference-engine/metal-resident-superblocks.ss`, `SBF-1..SBF-5`).
;;;
;;; Collapses multi-CB host<->GPU activation round-trips into single serial
;;; `MTLComputeCommandEncoder` tapes backed 100% by `gpu-dsl-unit` Scheme AST
;;; kernels (`Audit0ULP` clean, `0-ULP` batch invariant across `M >= 1`):
;;;   - `SBF-1`: `1-CB` Pre-Attn `RMSNorm -> Fused QKV` (keeps `bh` resident)
;;;   - `SBF-2`: `1-CB` Post-Attn + Dense FFN + Optional Tail Chain:
;;;       * `'none`: `WO -> [panorm] -> bh+=o -> FFN_Norm -> GLU -> W_down -> [pffnnorm] -> bh+=o`
;;;       * `'next-qkv`: chains `Next_PreNorm -> Next_QKV` (`3` CBs -> `1` CB!)
;;;       * `'final-lm`: chains `FinalNorm -> LM-Head -> [Softcap]` (`3` CBs -> `1` CB!)
;;;   - `SBF-3`: `1-CB` Final Epilogue `FinalNorm -> LM-Head -> [Softcap]`
;;;   - `SBF-4`: `1-CB` Hybrid-SSM `PreNorm -> {wqkv, wz, wa, wb}` (`4` CBs -> `1` CB!)
;;;   - `SBF-2a`: `1-CB` MoE/SSM Post-Attn `WO -> [panorm] -> bh+=o -> FFN_Norm`
;;;
;;; Strictly `< 340` LOC, zero OS mutexes, zero raw shader strings, `CSRC_DIFF = 0`.

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32->u32-bits u32s->u8v-le GpuTapeOps. tape-pack-dispatch!)
        :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-executor)

(export metal-resident-pre-attn-qkv!
        metal-resident-ssm-pre-proj!
        metal-resident-post-attn-norm!
        metal-resident-post-attn-dense-chain!
        metal-resident-final-lm-head!)

(declare (block) (standard-bindings) (extended-bindings))

(def +sb-eps-bits+ (f32->u32-bits 1e-5))
(def (%sb-ceil128 (n : :fixnum)) => :fixnum (fxquotient (fx+ n 127) 128))

(def (%pack-rmsnorm! ctx tape rec bx bw by (m : :fixnum) (d : :fixnum)) => :fixnum
  (tape-pack-dispatch! GpuTapeOps. tape rec 0 (metal-resident-ctx-pso-rms ctx) m 1 1 32 1 1
    (list (list 0 bx 0) (list 1 bw 0) (list 2 by 0))
    (list (list 3 (u32s->u8v-le (list m d +sb-eps-bits+)))))
  (fx+ rec 1))

(def (%pack-resadd! ctx tape rec bx bd (n : :fixnum)) => :fixnum
  (tape-pack-dispatch! GpuTapeOps. tape rec 0 (metal-resident-ctx-pso-resadd ctx)
    (%sb-ceil128 n) 1 1 128 1 1
    (list (list 0 bx 0) (list 1 bd 0))
    (list (list 2 (u32s->u8v-le (list n 0)))))
  (fx+ rec 1))

(def (%pack-softcap! ctx tape rec bl (n : :fixnum) (fcap : :flonum)) => :fixnum
  (tape-pack-dispatch! GpuTapeOps. tape rec 0 (metal-resident-ctx-pso-softcap ctx)
    (%sb-ceil128 n) 1 1 128 1 1
    (list (list 0 bl 0))
    (list (list 1 (u32s->u8v-le (list n (f32->u32-bits fcap))))))
  (fx+ rec 1))

(def (%pack-gemm! ctx tape rec bw bx by (rows : :fixnum) (cols : :fixnum) (m : :fixnum) (woff : :fixnum := 0)) => :fixnum
  (tape-pack-dispatch! GpuTapeOps. tape rec 0 (metal-resident-ctx-pso-gemm ctx)
    (metal-resident-ceil4 rows) (metal-resident-ceil4 m) 1 32 4 1
    (list (list 0 bw 0) (list 1 bx 0) (list 2 by 0))
    (list (list 3 (u32s->u8v-le (list rows cols m woff)))))
  (fx+ rec 1))

(def (%pack-glu! ctx tape rec bwg bwu bx ba (fdim : :fixnum) (hdim : :fixnum) (m : :fixnum) (act-k : :fixnum)) => :fixnum
  (tape-pack-dispatch! GpuTapeOps. tape rec 0 (metal-resident-ctx-pso-glu ctx)
    (metal-resident-ceil4 fdim) (metal-resident-ceil4 m) 1 32 4 1
    (list (list 0 bwg 0) (list 1 bwu 0) (list 2 bx 0) (list 3 ba 0))
    (list (list 4 (u32s->u8v-le (list fdim hdim m act-k 0 0)))))
  (fx+ rec 1))

(def (%copy-k-to-v! k-v v-v (m : :fixnum) (kvdim : :fixnum)) => :void
  (let plp ((p 0))
    (when (##fx< p m)
      (let ((kp (##vector-ref k-v p)) (vp (##vector-ref v-v p)))
        (let clp ((i 0))
          (when (##fx< i kvdim)
            (##f32vector-set! vp i (##f32vector-ref kp i))
            (clp (##fx+ i 1)))))
      (plp (##fx+ p 1))))
  (void))

;; ── SBF-1: 1-CB Pre-Attn `RMSNorm -> Fused QKV` (keeps `bh` hot in UMA) ──────

(def (metal-resident-pre-attn-qkv! rms-a wq wk wv k-eq-v h-v q-v k-v v-v
                                   (m : :fixnum) (qdim : :fixnum) (kvdim : :fixnum) (hdim : :fixnum)
                                   (h-resident? : :boolean := #f)) => :boolean
  (if (or (not (f32vector? rms-a)) (not (f32vector? wq)) (not (f32vector? wk))
          (and (not k-eq-v) (not (f32vector? wv)))
          (fx<= m 0) (fx<= qdim 0) (fx<= kvdim 0) (fx<= hdim 0)) #f
    (metal-resident-run-locked! (current-metal-resident-ctx)
      (* (+ qdim kvdim (if k-eq-v 0 kvdim)) hdim m)
      (lambda (ctx dev)
        (let* ((brms (metal-resident-ensure-weight-buf! ctx rms-a))
               (bwq  (metal-resident-ensure-weight-buf! ctx wq))
               (bwk  (metal-resident-ensure-weight-buf! ctx wk))
               (bwv  (if k-eq-v 0 (metal-resident-ensure-weight-buf! ctx wv)))
               (bh   (metal-resident-ensure-slot! ctx 5 (fx* m hdim 4)))
               (bx   (metal-resident-ensure-slot! ctx 0 (fx* m hdim 4)))
               (bq   (metal-resident-ensure-slot! ctx 1 (fx* m qdim 4)))
               (bk   (metal-resident-ensure-slot! ctx 2 (fx* m kvdim 4)))
               (bv   (if k-eq-v 0 (metal-resident-ensure-slot! ctx 3 (fx* m kvdim 4)))))
          (if (or (fx< brms 0) (fx< bwq 0) (fx< bwk 0) (fx< bwv 0)
                  (fx< bh 0) (fx< bx 0) (fx< bq 0) (fx< bk 0) (fx< bv 0)) #f
            (let ((tape (metal-resident-ctx-tape-u8 ctx)))
              (unless h-resident?
                (blind-gpu-dev-write-buf! dev bh 0 (metal-resident-pack-in! ctx h-v m hdim) (fx* m hdim 4)))
              (let* ((r (%pack-rmsnorm! ctx tape 0 bh brms bx m hdim))
                     (r (%pack-gemm! ctx tape r bwq bx bq qdim hdim m))
                     (r (%pack-gemm! ctx tape r bwk bx bk kvdim hdim m))
                     (r (if k-eq-v r (%pack-gemm! ctx tape r bwv bx bv kvdim hdim m))))
                (and (metal-resident-submit-and-wait! ctx r)
                     (begin
                       (metal-resident-read-out! ctx bq 1 q-v m qdim)
                       (metal-resident-read-out! ctx bk 2 k-v m kvdim)
                       (if k-eq-v (%copy-k-to-v! k-v v-v m kvdim)
                         (metal-resident-read-out! ctx bv 3 v-v m kvdim))
                       (metal-resident-record-superblock-telemetry! 'pre-qkv 0)
                       #t))))))))))

;; ── SBF-4: 1-CB Hybrid-SSM `PreNorm -> {wqkv, wz, wa, wb}` (`4 -> 1` CB!) ────

(def (metal-resident-ssm-pre-proj! rms-a wqkv wz wa wb h-v qkv-v z-v a-v b-v
                                   (m : :fixnum) (dqkv : :fixnum) (dv : :fixnum) (snh : :fixnum) (hdim : :fixnum)
                                   (h-resident? : :boolean := #f)) => :boolean
  (if (or (not (f32vector? rms-a)) (not (f32vector? wqkv)) (not (f32vector? wz))
          (not (f32vector? wa)) (not (f32vector? wb))
          (fx<= m 0) (fx<= dqkv 0) (fx<= dv 0) (fx<= snh 0) (fx<= hdim 0)) #f
    (metal-resident-run-locked! (current-metal-resident-ctx)
      (* (+ dqkv dv snh snh) hdim m)
      (lambda (ctx dev)
        (let* ((brms (metal-resident-ensure-weight-buf! ctx rms-a))
               (bwq  (metal-resident-ensure-weight-buf! ctx wqkv))
               (bwz  (metal-resident-ensure-weight-buf! ctx wz))
               (bwa  (metal-resident-ensure-weight-buf! ctx wa))
               (bwb  (metal-resident-ensure-weight-buf! ctx wb))
               (bh   (metal-resident-ensure-slot! ctx 5 (fx* m hdim 4)))
               (bx   (metal-resident-ensure-slot! ctx 0 (fx* m hdim 4)))
               (bq   (metal-resident-ensure-slot! ctx 1 (fx* m dqkv 4)))
               (bz   (metal-resident-ensure-slot! ctx 2 (fx* m dv 4)))
               (ba   (metal-resident-ensure-slot! ctx 3 (fx* m snh 4)))
               (bb   (metal-resident-ensure-slot! ctx 7 (fx* m snh 4))))
          (if (or (fx< brms 0) (fx< bwq 0) (fx< bwz 0) (fx< bwa 0) (fx< bwb 0)
                  (fx< bh 0) (fx< bx 0) (fx< bq 0) (fx< bz 0) (fx< ba 0) (fx< bb 0)) #f
            (let ((tape (metal-resident-ctx-tape-u8 ctx)))
              (unless h-resident?
                (blind-gpu-dev-write-buf! dev bh 0 (metal-resident-pack-in! ctx h-v m hdim) (fx* m hdim 4)))
              (let* ((r (%pack-rmsnorm! ctx tape 0 bh brms bx m hdim))
                     (r (%pack-gemm! ctx tape r bwq bx bq dqkv hdim m))
                     (r (%pack-gemm! ctx tape r bwz bx bz dv   hdim m))
                     (r (%pack-gemm! ctx tape r bwa bx ba snh  hdim m))
                     (r (%pack-gemm! ctx tape r bwb bx bb snh  hdim m)))
                (and (metal-resident-submit-and-wait! ctx r)
                     (begin
                       (metal-resident-read-out! ctx bq 1 qkv-v m dqkv)
                       (metal-resident-read-out! ctx bz 2 z-v   m dv)
                       (metal-resident-read-out! ctx ba 3 a-v   m snh)
                       (metal-resident-read-out! ctx bb 4 b-v   m snh)
                       (metal-resident-record-superblock-telemetry! 'ssm-pre 3)
                       #t))))))))))

;; ── SBF-2a: 1-CB Post-Attn `WO -> [panorm] -> Res -> FFN_RMSNorm` (MoE/SSM) ──

(def (metal-resident-post-attn-norm! wo panorm rms-f ao-v h-v xb-v
                                     (m : :fixnum) (hdim : :fixnum) (in-dim : :fixnum)
                                     (h-resident? : :boolean := #f) (read-h? : :boolean := #t)) => :boolean
  (if (or (not (f32vector? wo)) (not (f32vector? rms-f))
          (and panorm (not (f32vector? panorm)))
          (fx<= m 0) (fx<= hdim 0) (fx<= in-dim 0)) #f
    (metal-resident-run-locked! (current-metal-resident-ctx) (* hdim in-dim m)
      (lambda (ctx dev)
        (let* ((bwo  (metal-resident-ensure-weight-buf! ctx wo))
               (bpan (if panorm (metal-resident-ensure-weight-buf! ctx panorm) 0))
               (brmf (metal-resident-ensure-weight-buf! ctx rms-f))
               (bao  (metal-resident-ensure-slot! ctx 7 (fx* m in-dim 4)))
               (bo   (metal-resident-ensure-slot! ctx 6 (fx* m hdim 4)))
               (bh   (metal-resident-ensure-slot! ctx 5 (fx* m hdim 4)))
               (bx   (metal-resident-ensure-slot! ctx 0 (fx* m hdim 4))))
          (if (or (fx< bwo 0) (fx< bpan 0) (fx< brmf 0)
                  (fx< bao 0) (fx< bo 0) (fx< bh 0) (fx< bx 0)) #f
            (let ((tape (metal-resident-ctx-tape-u8 ctx)))
              (blind-gpu-dev-write-buf! dev bao 0 (metal-resident-pack-in! ctx ao-v m in-dim) (fx* m in-dim 4))
              (unless h-resident?
                (blind-gpu-dev-write-buf! dev bh 0 (metal-resident-pack-in! ctx h-v m hdim) (fx* m hdim 4)))
              (let* ((r (%pack-gemm! ctx tape 0 bwo bao bo hdim in-dim m))
                     (r (if panorm (%pack-rmsnorm! ctx tape r bo bpan bo m hdim) r))
                     (r (%pack-resadd! ctx tape r bh bo (fx* m hdim)))
                     (r (%pack-rmsnorm! ctx tape r bh brmf bx m hdim)))
                (and (metal-resident-submit-and-wait! ctx r)
                     (begin
                       (metal-resident-read-out! ctx bx 1 xb-v m hdim)
                       (when read-h? (metal-resident-read-out! ctx bh 2 h-v m hdim))
                       (metal-resident-record-superblock-telemetry! 'post-attn 0)
                       #t))))))))))

;; ── SBF-2b: 1-CB Post-Attn + Dense FFN + Optional Next-QKV or Final LM-Head ──

(def (metal-resident-post-attn-dense-chain!
       wo panorm rms-f wg wu wd (act-k : :fixnum) pffnnorm
       ao-v h-v (m : :fixnum) (hdim : :fixnum) (qdim : :fixnum) (fdim : :fixnum)
       (h-resident? : :boolean) tail-kind tail-args) => :boolean
  (if (or (not (f32vector? wo)) (not (f32vector? rms-f))
          (not (f32vector? wg)) (not (f32vector? wu)) (not (f32vector? wd))
          (and panorm (not (f32vector? panorm)))
          (and pffnnorm (not (f32vector? pffnnorm)))
          (fx<= m 0) (fx<= hdim 0) (fx<= qdim 0) (fx<= fdim 0)) #f
    (let ((tail-macs
            (cond
              ((eq? tail-kind 'next-qkv)
               (let ((qd2 (vector-ref tail-args 8)) (kvd2 (vector-ref tail-args 9))
                     (kev2 (vector-ref tail-args 4)))
                 (* (+ qd2 kvd2 (if kev2 0 kvd2)) hdim m)))
              ((eq? tail-kind 'final-lm)
               (* (vector-ref tail-args 4) hdim m))
              (else 0))))
      (metal-resident-run-locked! (current-metal-resident-ctx)
        (+ (* (+ qdim (* 3 fdim)) hdim m) tail-macs)
        (lambda (ctx dev)
          (let* ((bwo  (metal-resident-ensure-weight-buf! ctx wo))
                 (bpan (if panorm (metal-resident-ensure-weight-buf! ctx panorm) 0))
                 (brmf (metal-resident-ensure-weight-buf! ctx rms-f))
                 (bwg  (metal-resident-ensure-weight-buf! ctx wg))
                 (bwu  (metal-resident-ensure-weight-buf! ctx wu))
                 (bwd  (metal-resident-ensure-weight-buf! ctx wd))
                 (bpff (if pffnnorm (metal-resident-ensure-weight-buf! ctx pffnnorm) 0))
                 (bao  (metal-resident-ensure-slot! ctx 7 (fx* m qdim 4)))
                 (bo   (metal-resident-ensure-slot! ctx 6 (fx* m hdim 4)))
                 (bh   (metal-resident-ensure-slot! ctx 5 (fx* m hdim 4)))
                 (bx   (metal-resident-ensure-slot! ctx 0 (fx* m hdim 4)))
                 (ba   (metal-resident-ensure-slot! ctx 4 (fx* m fdim 4))))
            (if (or (fx< bwo 0) (fx< bpan 0) (fx< brmf 0) (fx< bwg 0) (fx< bwu 0) (fx< bwd 0)
                    (fx< bpff 0) (fx< bao 0) (fx< bo 0) (fx< bh 0) (fx< bx 0) (fx< ba 0)) #f
              (let ((tape (metal-resident-ctx-tape-u8 ctx)))
                (blind-gpu-dev-write-buf! dev bao 0 (metal-resident-pack-in! ctx ao-v m qdim) (fx* m qdim 4))
                (unless h-resident?
                  (blind-gpu-dev-write-buf! dev bh 0 (metal-resident-pack-in! ctx h-v m hdim) (fx* m hdim 4)))
                (let* ((r (%pack-gemm! ctx tape 0 bwo bao bo hdim qdim m))
                       (r (if panorm (%pack-rmsnorm! ctx tape r bo bpan bo m hdim) r))
                       (r (%pack-resadd! ctx tape r bh bo (fx* m hdim)))
                       (r (%pack-rmsnorm! ctx tape r bh brmf bx m hdim))
                       (r (%pack-glu! ctx tape r bwg bwu bx ba fdim hdim m act-k))
                       (r (%pack-gemm! ctx tape r bwd ba bo hdim fdim m))
                       (r (if pffnnorm (%pack-rmsnorm! ctx tape r bo bpff bo m hdim) r))
                       (r (%pack-resadd! ctx tape r bh bo (fx* m hdim))))
                  (cond
                    ((eq? tail-kind 'next-qkv)
                     (let* ((rmsa2 (vector-ref tail-args 0)) (wq2 (vector-ref tail-args 1))
                            (wk2 (vector-ref tail-args 2)) (wv2 (vector-ref tail-args 3))
                            (kev2 (vector-ref tail-args 4)) (qv2 (vector-ref tail-args 5))
                            (kv2 (vector-ref tail-args 6)) (vv2 (vector-ref tail-args 7))
                            (qd2 (vector-ref tail-args 8)) (kvd2 (vector-ref tail-args 9))
                            (brms2 (metal-resident-ensure-weight-buf! ctx rmsa2))
                            (bwq2  (metal-resident-ensure-weight-buf! ctx wq2))
                            (bwk2  (metal-resident-ensure-weight-buf! ctx wk2))
                            (bwv2  (if kev2 0 (metal-resident-ensure-weight-buf! ctx wv2)))
                            (bq2   (metal-resident-ensure-slot! ctx 1 (fx* m qd2 4)))
                            (bk2   (metal-resident-ensure-slot! ctx 2 (fx* m kvd2 4)))
                            (bv2   (if kev2 0 (metal-resident-ensure-slot! ctx 3 (fx* m kvd2 4)))))
                       (if (or (fx< brms2 0) (fx< bwq2 0) (fx< bwk2 0) (fx< bwv2 0)
                               (fx< bq2 0) (fx< bk2 0) (fx< bv2 0)) #f
                         (let* ((r (%pack-rmsnorm! ctx tape r bh brms2 bx m hdim))
                                (r (%pack-gemm! ctx tape r bwq2 bx bq2 qd2 hdim m))
                                (r (%pack-gemm! ctx tape r bwk2 bx bk2 kvd2 hdim m))
                                (r (if kev2 r (%pack-gemm! ctx tape r bwv2 bx bv2 kvd2 hdim m))))
                           (and (metal-resident-submit-and-wait! ctx r)
                                (begin
                                  (metal-resident-read-out! ctx bq2 1 qv2 m qd2)
                                  (metal-resident-read-out! ctx bk2 2 kv2 m kvd2)
                                  (if kev2 (%copy-k-to-v! kv2 vv2 m kvd2)
                                    (metal-resident-read-out! ctx bv2 3 vv2 m kvd2))
                                  (metal-resident-record-superblock-telemetry! 'chain-next 2)
                                  #t))))))
                    ((eq? tail-kind 'final-lm)
                     (let* ((rms-fin (vector-ref tail-args 0)) (lm-head (vector-ref tail-args 1))
                            (fcap (vector-ref tail-args 2)) (lo-v (vector-ref tail-args 3))
                            (vsz (vector-ref tail-args 4))
                            (brmf2 (metal-resident-ensure-weight-buf! ctx rms-fin))
                            (blmw  (metal-resident-ensure-weight-buf! ctx lm-head))
                            (bl    (metal-resident-ensure-slot! ctx 1 (fx* m vsz 4))))
                       (if (or (fx< brmf2 0) (fx< blmw 0) (fx< bl 0)) #f
                         (let* ((r (%pack-rmsnorm! ctx tape r bh brmf2 bx m hdim))
                                (r (%pack-gemm! ctx tape r blmw bx bl vsz hdim m))
                                (r (if (fl> fcap 0.0) (%pack-softcap! ctx tape r bl (fx* m vsz) fcap) r)))
                           (and (metal-resident-submit-and-wait! ctx r)
                                (begin
                                  (metal-resident-read-out! ctx bl 1 lo-v m vsz)
                                  (metal-resident-read-out! ctx bh 2 h-v  m hdim)
                                  (metal-resident-record-superblock-telemetry! 'chain-lm 2)
                                  #t))))))
                    (else
                     (and (metal-resident-submit-and-wait! ctx r)
                          (begin
                            (metal-resident-read-out! ctx bh 1 h-v m hdim)
                            (metal-resident-record-superblock-telemetry! 'dense-ffn 1)
                            #t)))))))))))))

;; ── SBF-3: 1-CB Final Epilogue `FinalNorm -> LM-Head -> [Softcap]` ───────────

(def (metal-resident-final-lm-head! rms-fin lm-head (fcap : :flonum) h-v lo-v
                                    (n-eval : :fixnum) (vsz : :fixnum) (hdim : :fixnum)
                                    (h-resident? : :boolean := #f)) => :boolean
  (if (or (not (f32vector? rms-fin)) (not (f32vector? lm-head))
          (fx<= n-eval 0) (fx<= vsz 0) (fx<= hdim 0)) #f
    (metal-resident-run-locked! (current-metal-resident-ctx) (* vsz hdim n-eval)
      (lambda (ctx dev)
        (let* ((brmf (metal-resident-ensure-weight-buf! ctx rms-fin))
               (blmw (metal-resident-ensure-weight-buf! ctx lm-head))
               (bh   (metal-resident-ensure-slot! ctx 5 (fx* n-eval hdim 4)))
               (bx   (metal-resident-ensure-slot! ctx 0 (fx* n-eval hdim 4)))
               (bl   (metal-resident-ensure-slot! ctx 1 (fx* n-eval vsz 4))))
          (if (or (fx< brmf 0) (fx< blmw 0) (fx< bh 0) (fx< bx 0) (fx< bl 0)) #f
            (let ((tape (metal-resident-ctx-tape-u8 ctx)))
              (unless h-resident?
                (blind-gpu-dev-write-buf! dev bh 0 (metal-resident-pack-in! ctx h-v n-eval hdim) (fx* n-eval hdim 4)))
              (let* ((r (%pack-rmsnorm! ctx tape 0 bh brmf bx n-eval hdim))
                     (r (%pack-gemm! ctx tape r blmw bx bl vsz hdim n-eval))
                     (r (if (fl> fcap 0.0) (%pack-softcap! ctx tape r bl (fx* n-eval vsz) fcap) r)))
                (and (metal-resident-submit-and-wait! ctx r)
                     (begin
                       (metal-resident-read-out! ctx bl 1 lo-v n-eval vsz)
                       (metal-resident-record-superblock-telemetry! 'final-lm 0)
                       #t))))))))))
