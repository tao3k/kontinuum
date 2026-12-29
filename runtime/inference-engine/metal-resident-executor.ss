;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Resident Metal UMA Dataplane Executor (`runtime/inference-engine/metal-resident-executor.ss`).
;;;
;;; Converges `engine-batch-exec!` / `engine-batch-submit-async!` on `"metal"` engines
;;; onto Apple Silicon Metal 3 UMA via the 13 blind GPU primitives (`CSRC_DIFF = 0`):
;;;   - `RMU-1..4`: Weight-identity UMA cache, 1-CB fused QKV/FFN, `0-ULP` SIMD32, FP64 firewall
;;;   - `SBF-1..5`: Shared PSOs (`gemm`, `glu`, `rms`, `resadd`, `softcap`) & 8 scratch slots
;;;   - `WM-1..4`: Attention PSOs (`attn-prep`, `sdpa`), dynamic `256B` tape, and KV mirror table
;;; Strictly `< 385` LOC, zero OS mutexes, zero raw shader strings.

(import :std/sync/atomic :std/sync/concurrent
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u32s->u8v-le GpuTapeOps. tape-pack-dispatch!)
        :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
        (only-in :tao3k/kontinuum/runtime/inference-engine/metal-resident-kernels-ast
                 render-resident-uma-kernels-source)
        (only-in :tao3k/kontinuum/runtime/inference-engine/metal-resident-attention-ast
                 render-resident-attention-kernels-source)
        (only-in :tao3k/kontinuum/std/contracts/host-device-port-capability
                 host-wake-pipe-open host-wake-pipe-drain!
                 host-wake-pipe-wait-input! host-wake-pipe-close! host-device-foreign-handle?))

(export current-metal-resident-ctx metal-resident-ctx?
        metal-resident-ctx-tape-u8 metal-resident-ctx-kv-tbl
        metal-resident-ctx-pso-gemm metal-resident-ctx-pso-glu metal-resident-ctx-pso-rms
        metal-resident-ctx-pso-resadd metal-resident-ctx-pso-softcap
        metal-resident-ctx-pso-attn-prep metal-resident-ctx-pso-sdpa
        metal-resident-roofline-mac-floor metal-resident-set-roofline-mac-floor!
        metal-resident-telemetry-reset! metal-resident-telemetry-snapshot
        metal-resident-record-firewall-skip! metal-resident-record-superblock-telemetry!
        metal-resident-record-whole-model-telemetry!
        metal-resident-acquire-for-owner! metal-resident-reclaim-owner! metal-resident-release-owner!
        metal-resident-run-locked! metal-resident-retire-buf! metal-resident-ensure-tape!
        metal-resident-ensure-weight-buf! metal-resident-ensure-slot!
        metal-resident-pack-in! metal-resident-read-out! metal-resident-submit-and-wait!
        metal-resident-ceil4 metal-resident-matvec-batch! metal-resident-fused-qkv! metal-resident-fused-ffn!)

(declare (block) (standard-bindings) (extended-bindings))

(def current-metal-resident-ctx (make-parameter #f))
(def *mr-roofline-mac-floor*    (make-atomic-fxbox 131072))
(def *mr-gpu-dispatches*        (make-atomic-fxbox 0))
(def *mr-fused-qkv-cbs*         (make-atomic-fxbox 0))
(def *mr-fused-ffn-cbs*         (make-atomic-fxbox 0))
(def *mr-gemm-cbs*              (make-atomic-fxbox 0))
(def *mr-superblock-cbs*        (make-atomic-fxbox 0))
(def *mr-chained-layer-cbs*     (make-atomic-fxbox 0))
(def *mr-terminal-lm-cbs*       (make-atomic-fxbox 0))
(def *mr-ssm-pre-cbs*           (make-atomic-fxbox 0))
(def *mr-whole-model-1cb-waves* (make-atomic-fxbox 0))
(def *mr-gpu-sdpa-dispatches*   (make-atomic-fxbox 0))
(def *mr-gpu-kv-hits*           (make-atomic-fxbox 0))
(def *mr-gpu-kv-hydrations*     (make-atomic-fxbox 0))
(def *mr-cbs-eliminated*        (make-atomic-fxbox 0))
(def *mr-weight-hits*           (make-atomic-fxbox 0))
(def *mr-weight-misses*         (make-atomic-fxbox 0))
(def *mr-weight-upload-bytes*   (make-atomic-fxbox 0))
(def *mr-roofline-skips*        (make-atomic-fxbox 0))
(def *mr-firewall-skips*        (make-atomic-fxbox 0))
(def *mr-reclaim-passes*        (make-atomic-fxbox 0))

(def (%mr-inc! b (d : :fixnum := 1))
  (when (fx> d 0) (atomic-fxbox-fetch-add! b d (memory-order relaxed))))
(def (%mr-get b) (atomic-fxbox-ref b (memory-order acquire)))

(def (metal-resident-roofline-mac-floor) => :fixnum (%mr-get *mr-roofline-mac-floor*))
(def (metal-resident-set-roofline-mac-floor! (n : :fixnum)) => :void
  (atomic-fxbox-set! *mr-roofline-mac-floor* (fxmax 0 n) (memory-order release)) (void))
(def (metal-resident-record-firewall-skip!) => :void (%mr-inc! *mr-firewall-skips*) (void))

(def (metal-resident-record-superblock-telemetry! kind (elim : :fixnum)) => :void
  (%mr-inc! *mr-gpu-dispatches*) (%mr-inc! *mr-superblock-cbs*) (%mr-inc! *mr-cbs-eliminated* elim)
  (cond
    ((eq? kind 'pre-qkv)    (%mr-inc! *mr-fused-qkv-cbs*))
    ((eq? kind 'ssm-pre)    (%mr-inc! *mr-ssm-pre-cbs*))
    ((eq? kind 'chain-next) (%mr-inc! *mr-chained-layer-cbs*) (%mr-inc! *mr-fused-ffn-cbs*) (%mr-inc! *mr-fused-qkv-cbs*))
    ((eq? kind 'chain-lm)   (%mr-inc! *mr-terminal-lm-cbs*) (%mr-inc! *mr-fused-ffn-cbs*))
    ((eq? kind 'dense-ffn)  (%mr-inc! *mr-fused-ffn-cbs*))
    ((eq? kind 'final-lm)   (%mr-inc! *mr-terminal-lm-cbs*)))
  (void))

(def (metal-resident-record-whole-model-telemetry! (sdpa-n : :fixnum) (kv-hits : :fixnum)
                                                   (kv-hyds : :fixnum) (elim : :fixnum)) => :void
  (%mr-inc! *mr-gpu-dispatches*) (%mr-inc! *mr-superblock-cbs*) (%mr-inc! *mr-whole-model-1cb-waves*)
  (%mr-inc! *mr-gpu-sdpa-dispatches* sdpa-n) (%mr-inc! *mr-gpu-kv-hits* kv-hits)
  (%mr-inc! *mr-gpu-kv-hydrations* kv-hyds) (%mr-inc! *mr-cbs-eliminated* elim)
  (void))

(def (metal-resident-telemetry-reset!) => :void
  (for-each (lambda (b) (atomic-fxbox-set! b 0 (memory-order release)))
            (list *mr-gpu-dispatches* *mr-fused-qkv-cbs* *mr-fused-ffn-cbs* *mr-gemm-cbs*
                  *mr-superblock-cbs* *mr-chained-layer-cbs* *mr-terminal-lm-cbs*
                  *mr-ssm-pre-cbs* *mr-whole-model-1cb-waves* *mr-gpu-sdpa-dispatches*
                  *mr-gpu-kv-hits* *mr-gpu-kv-hydrations* *mr-cbs-eliminated*
                  *mr-weight-hits* *mr-weight-misses* *mr-weight-upload-bytes*
                  *mr-roofline-skips* *mr-firewall-skips* *mr-reclaim-passes*))
  (void))

(def (metal-resident-telemetry-snapshot)
  (list
    (cons 'gpu_dispatches        (%mr-get *mr-gpu-dispatches*))
    (cons 'fused_qkv_cbs         (%mr-get *mr-fused-qkv-cbs*))
    (cons 'fused_ffn_cbs         (%mr-get *mr-fused-ffn-cbs*))
    (cons 'gemm_cbs              (%mr-get *mr-gemm-cbs*))
    (cons 'superblock_cbs        (%mr-get *mr-superblock-cbs*))
    (cons 'chained_layer_cbs     (%mr-get *mr-chained-layer-cbs*))
    (cons 'terminal_lm_cbs       (%mr-get *mr-terminal-lm-cbs*))
    (cons 'ssm_pre_cbs           (%mr-get *mr-ssm-pre-cbs*))
    (cons 'whole_model_1cb_waves (%mr-get *mr-whole-model-1cb-waves*))
    (cons 'gpu_sdpa_dispatches   (%mr-get *mr-gpu-sdpa-dispatches*))
    (cons 'gpu_kv_hits           (%mr-get *mr-gpu-kv-hits*))
    (cons 'gpu_kv_hydrations     (%mr-get *mr-gpu-kv-hydrations*))
    (cons 'cbs_eliminated        (%mr-get *mr-cbs-eliminated*))
    (cons 'weight_cache_hits     (%mr-get *mr-weight-hits*))
    (cons 'weight_cache_misses   (%mr-get *mr-weight-misses*))
    (cons 'weight_upload_bytes   (%mr-get *mr-weight-upload-bytes*))
    (cons 'roofline_cpu_skips    (%mr-get *mr-roofline-skips*))
    (cons 'firewall_cpu_skips    (%mr-get *mr-firewall-skips*))
    (cons 'reclaim_passes        (%mr-get *mr-reclaim-passes*))
    (cons 'roofline_mac_floor    (metal-resident-roofline-mac-floor))))

(def *mr-compiled-msl-src*      (make-atomic-box #f))
(def *mr-compiled-attn-msl-src* (make-atomic-box #f))

(def (%mr-msl-source!)
  (or (atomic-box-ref *mr-compiled-msl-src* (memory-order acquire))
      (let ((s (render-resident-uma-kernels-source #f)))
        (atomic-box-set! *mr-compiled-msl-src* s (memory-order release)) s)))

(def (%mr-attn-msl-source!)
  (or (atomic-box-ref *mr-compiled-attn-msl-src* (memory-order acquire))
      (let ((s (render-resident-attention-kernels-source #f)))
        (atomic-box-set! *mr-compiled-attn-msl-src* s (memory-order release)) s)))

;; Scratch slots: 0=X, 1=Y0/Q/Logits, 2=Y1/K, 3=Y2/V, 4=Act, 5=H(resident), 6=O, 7=Y3/AO.
(defstruct metal-resident-ctx
  (gate closed-box dev wake-idev wake-dbuf
   pso-gemm pso-glu pso-rms pso-resadd pso-softcap pso-attn-prep pso-sdpa
   weight-tbl kv-tbl tape-u8 sbufs scaps hvecs)
  final: #t)

(def +mr-owner-table+ (make-concurrent-table 16 eq? eq?-hash))

(def (%mr-attach-wake-pipe! dev)
  (with-catch (lambda (_e) (values #f #f))
    (lambda ()
      (let-values (((idev ofd) (host-wake-pipe-open)))
        (if (and (host-device-foreign-handle? idev) (fixnum? ofd) (fx>= ofd 0))
          (let ((rc (blind-gpu-dev-bind-file-range! dev "" ofd (bitwise-ior #x0200000000000000 1))))
            (if (and (fixnum? rc) (fx= rc 0))
              (values idev (make-u8vector 64 0))
              (begin (host-wake-pipe-close! idev) (values #f #f))))
          (begin (host-wake-pipe-close! idev) (values #f #f)))))))

(def (%mr-create-ctx!)
  (with-catch (lambda (_e) #f)
    (lambda ()
      (let ((dev (blind-gpu-dev-create)))
        (if (not dev) #f
          (let* ((l0 (blind-gpu-dev-load-library! dev 0 (%mr-msl-source!) 0))
                 (l1 (and (fx>= l0 0) (blind-gpu-dev-load-library! dev 1 (%mr-attn-msl-source!) 0)))
                 (pg   (and l1 (fx>= l1 0) (blind-gpu-dev-resolve-pso! dev 0 "kont_res_gemm_f32" 0 0 0 0)))
                 (pglu (and (fixnum? pg)   (fx>= pg 0)   (blind-gpu-dev-resolve-pso! dev 0 "kont_res_fused_glu_act_f32" 0 0 0 0)))
                 (prms (and (fixnum? pglu) (fx>= pglu 0) (blind-gpu-dev-resolve-pso! dev 0 "kont_res_rmsnorm_f32" 0 0 0 0)))
                 (pres (and (fixnum? prms) (fx>= prms 0) (blind-gpu-dev-resolve-pso! dev 0 "kont_res_resadd_f32" 0 0 0 0)))
                 (pcap (and (fixnum? pres) (fx>= pres 0) (blind-gpu-dev-resolve-pso! dev 0 "kont_res_softcap_f32" 0 0 0 0)))
                 (papr (and (fixnum? pcap) (fx>= pcap 0) (blind-gpu-dev-resolve-pso! dev 1 "kont_res_qk_norm_rope_kv_append_f32" 0 0 0 0)))
                 (psdp (and (fixnum? papr) (fx>= papr 0) (blind-gpu-dev-resolve-pso! dev 1 "kont_res_online_sdpa_f32" 0 0 0 0))))
            (if (and (fixnum? psdp) (fx>= psdp 0))
              (let-values (((idev dbuf) (%mr-attach-wake-pipe! dev)))
                (make-metal-resident-ctx
                  (make-completion-fifo-gate 'metal-resident-ctx) (make-atomic-fxbox 0)
                  dev idev dbuf pg pglu prms pres pcap papr psdp
                  (make-hash-table-eq) (make-hash-table-eq) (make-u8vector 4096 0)
                  (make-s32vector 8 -1) (make-s32vector 8 0) (make-vector 6 #f)))
              (begin (blind-gpu-dev-close! dev) #f))))))))

(def (metal-resident-acquire-for-owner! owner)
  (let ((hit (concurrent-table-ref +mr-owner-table+ owner #f)))
    (if (and (metal-resident-ctx? hit) (fx= (%mr-get (metal-resident-ctx-closed-box hit)) 0))
      hit
      (let ((fresh (%mr-create-ctx!)))
        (when fresh (concurrent-table-set! +mr-owner-table+ owner fresh))
        fresh))))

(def (metal-resident-retire-buf! dev bid)
  (when (and dev (fixnum? bid) (fx>= bid 0)) (blind-gpu-dev-alloc-buf! dev 0 bid)))

(def (metal-resident-reclaim-owner! owner)
  (let ((ctx (concurrent-table-ref +mr-owner-table+ owner #f)))
    (when (metal-resident-ctx? ctx)
      (with-completion-fifo-gate (metal-resident-ctx-gate ctx)
        (when (fx= (%mr-get (metal-resident-ctx-closed-box ctx)) 0)
          (let ((dev (metal-resident-ctx-dev ctx))
                (wt  (metal-resident-ctx-weight-tbl ctx))
                (kt  (metal-resident-ctx-kv-tbl ctx)))
            (hash-for-each (lambda (_k e) (when (vector? e) (metal-resident-retire-buf! dev (vector-ref e 0)))) wt)
            (hash-clear! wt)
            (hash-for-each (lambda (_k e)
                             (when (vector? e)
                               (metal-resident-retire-buf! dev (vector-ref e 0))
                               (metal-resident-retire-buf! dev (vector-ref e 1)))) kt)
            (hash-clear! kt))
          (%mr-inc! *mr-reclaim-passes*)))))
  (void))

(def (metal-resident-release-owner! owner)
  (let ((ctx (concurrent-table-ref +mr-owner-table+ owner #f)))
    (when (metal-resident-ctx? ctx)
      (concurrent-table-delete! +mr-owner-table+ owner)
      (with-completion-fifo-gate (metal-resident-ctx-gate ctx)
        (when (fx= (atomic-fxbox-compare-and-swap!
                     (metal-resident-ctx-closed-box ctx) 0 1 (memory-order acquire-release)) 0)
          (let ((dev (metal-resident-ctx-dev ctx)) (idev (metal-resident-ctx-wake-idev ctx)))
            (hash-clear! (metal-resident-ctx-weight-tbl ctx))
            (hash-clear! (metal-resident-ctx-kv-tbl ctx))
            (when idev
              (with-catch (lambda (_e) (void))
                (lambda ()
                  (blind-gpu-dev-bind-file-range! dev "" #xFFFFFFFF (bitwise-ior #x0200000000000000 3))
                  (host-wake-pipe-close! idev))))
            (blind-gpu-dev-close! dev)
            (set! (metal-resident-ctx-dev ctx) #f)
            (set! (metal-resident-ctx-wake-idev ctx) #f))))))
  (void))

(def (metal-resident-ensure-tape! ctx (need-recs : :fixnum)) => :u8vector
  (let* ((nb (fxmax 4096 (fx* need-recs 256))) (cur (metal-resident-ctx-tape-u8 ctx)))
    (if (fx>= (u8vector-length cur) nb) cur
      (let ((nv (make-u8vector nb 0))) (set! (metal-resident-ctx-tape-u8 ctx) nv) nv))))

(def (metal-resident-ensure-weight-buf! ctx (w : :f32vector))
  (let* ((wt (metal-resident-ctx-weight-tbl ctx)) (len (f32vector-length w)) (hit (hash-get wt w)))
    (if (and (vector? hit) (fx= (vector-ref hit 1) len))
      (begin (%mr-inc! *mr-weight-hits*) (vector-ref hit 0))
      (let* ((dev (metal-resident-ctx-dev ctx)) (nb (fx* len 4)) (bid (blind-gpu-dev-alloc-buf! dev nb 0)))
        (if (fx< bid 0) -1
          (if (fx< (blind-gpu-dev-write-buf! dev bid 0 w nb) 0)
            (begin (metal-resident-retire-buf! dev bid) -1)
            (begin
              (when (vector? hit) (metal-resident-retire-buf! dev (vector-ref hit 0)))
              (hash-put! wt w (vector bid len))
              (%mr-inc! *mr-weight-misses*) (%mr-inc! *mr-weight-upload-bytes* nb) bid)))))))

(def (metal-resident-ensure-slot! ctx (slot : :fixnum) (need-bytes : :fixnum))
  (let* ((sbufs (metal-resident-ctx-sbufs ctx)) (scaps (metal-resident-ctx-scaps ctx))
         (cur (s32vector-ref sbufs slot)) (cap (s32vector-ref scaps slot)))
    (if (and (fx>= cur 0) (fx>= cap need-bytes)) cur
      (let* ((dev (metal-resident-ctx-dev ctx)) (ab (fxmax 4096 need-bytes))
             (nid (blind-gpu-dev-alloc-buf! dev ab 0)))
        (if (fx< nid 0) -1
          (begin (when (fx>= cur 0) (metal-resident-retire-buf! dev cur))
                 (s32vector-set! sbufs slot nid) (s32vector-set! scaps slot ab) nid))))))

(def (%mr-host-slot! ctx (hslot : :fixnum) (need : :fixnum))
  (let* ((hv (metal-resident-ctx-hvecs ctx)) (cur (vector-ref hv hslot)))
    (if (and (f32vector? cur) (fx>= (f32vector-length cur) need)) cur
      (let ((nv (make-f32vector need 0.0))) (vector-set! hv hslot nv) nv))))

(def (metal-resident-pack-in! ctx rows-vec (m : :fixnum) (d : :fixnum))
  (if (fx= m 1) (vector-ref rows-vec 0)
    (let ((dst (%mr-host-slot! ctx 0 (fx* m d))))
      (let plp ((p 0))
        (when (##fx< p m)
          (let ((src (##vector-ref rows-vec p)) (off (##fx* p d)))
            (let klp ((k 0)) (when (##fx< k d) (##f32vector-set! dst (##fx+ off k) (##f32vector-ref src k)) (klp (##fx+ k 1)))))
          (plp (##fx+ p 1))))
      dst)))

(def (metal-resident-read-out! ctx (dev-buf : :fixnum) (hslot : :fixnum) outs-vec (m : :fixnum) (d : :fixnum))
  (let ((nb (fx* m d 4)))
    (if (fx= m 1)
      (blind-gpu-dev-read-buf! (metal-resident-ctx-dev ctx) dev-buf 0 (vector-ref outs-vec 0) nb)
      (let ((src (%mr-host-slot! ctx hslot (fx* m d))))
        (blind-gpu-dev-read-buf! (metal-resident-ctx-dev ctx) dev-buf 0 src nb)
        (let plp ((p 0))
          (when (##fx< p m)
            (let ((dst (##vector-ref outs-vec p)) (off (##fx* p d)))
              (let klp ((k 0)) (when (##fx< k d) (##f32vector-set! dst k (##f32vector-ref src (##fx+ off k))) (klp (##fx+ k 1)))))
            (plp (##fx+ p 1))))))))

(def (metal-resident-submit-and-wait! ctx (n-disp : :fixnum)) => :boolean
  (let* ((dev (metal-resident-ctx-dev ctx))
         (tk  (blind-gpu-dev-submit-tape! dev (metal-resident-ctx-tape-u8 ctx) n-disp)))
    (if (fx< tk 0) #f
      (let ((idev (metal-resident-ctx-wake-idev ctx)) (dbuf (metal-resident-ctx-wake-dbuf ctx)))
        (let ((rc (if idev
                    (let lp ()
                      (if (not (fx= (blind-gpu-dev-poll-ticket dev tk) 0))
                        (blind-gpu-dev-wait-ticket! dev tk)
                        (begin (host-wake-pipe-drain! idev dbuf)
                               (if (not (fx= (blind-gpu-dev-poll-ticket dev tk) 0))
                                 (blind-gpu-dev-wait-ticket! dev tk)
                                 (begin (host-wake-pipe-wait-input! idev 0.002) (lp))))))
                    (blind-gpu-dev-wait-ticket! dev tk))))
          (blind-gpu-dev-release-tickets! dev) (fx>= rc 0))))))

(def (metal-resident-ceil4 (n : :fixnum)) => :fixnum (fxquotient (fx+ n 3) 4))

(def (metal-resident-run-locked! ctx macs fn) => :boolean
  (if (not (metal-resident-ctx? ctx)) #f
    (if (< macs (metal-resident-roofline-mac-floor))
      (begin (%mr-inc! *mr-roofline-skips*) #f)
      (if (with-completion-fifo-gate (metal-resident-ctx-gate ctx)
            (if (not (fx= (%mr-get (metal-resident-ctx-closed-box ctx)) 0))
              #f (fn ctx (metal-resident-ctx-dev ctx))))
        #t #f))))

(def (metal-resident-matvec-batch! w (w-off : :fixnum) xbs-vec outs-vec (m : :fixnum) (rows : :fixnum) (cols : :fixnum)) => :boolean
  (if (or (not (f32vector? w)) (fx<= m 0) (fx<= rows 0) (fx<= cols 0)) #f
    (metal-resident-run-locked! (current-metal-resident-ctx) (* rows cols m)
      (lambda (ctx dev)
        (let* ((bw (metal-resident-ensure-weight-buf! ctx w))
               (bx (metal-resident-ensure-slot! ctx 0 (fx* m cols 4)))
               (by (metal-resident-ensure-slot! ctx 1 (fx* m rows 4))))
          (if (or (fx< bw 0) (fx< bx 0) (fx< by 0)) #f
            (begin
              (blind-gpu-dev-write-buf! dev bx 0 (metal-resident-pack-in! ctx xbs-vec m cols) (fx* m cols 4))
              (tape-pack-dispatch! GpuTapeOps. (metal-resident-ctx-tape-u8 ctx) 0 0
                (metal-resident-ctx-pso-gemm ctx) (metal-resident-ceil4 rows) (metal-resident-ceil4 m) 1 32 4 1
                (list (list 0 bw 0) (list 1 bx 0) (list 2 by 0))
                (list (list 3 (u32s->u8v-le (list rows cols m w-off)))))
              (and (metal-resident-submit-and-wait! ctx 1)
                   (begin (metal-resident-read-out! ctx by 1 outs-vec m rows)
                          (%mr-inc! *mr-gpu-dispatches*) (%mr-inc! *mr-gemm-cbs*) #t)))))))))

(def (metal-resident-fused-qkv! wq wk wv k-eq-v xbs-vec q-v k-v v-v (m : :fixnum) (qdim : :fixnum) (kvdim : :fixnum) (hdim : :fixnum)) => :boolean
  (if (or (not (f32vector? wq)) (not (f32vector? wk)) (and (not k-eq-v) (not (f32vector? wv)))
          (fx<= m 0) (fx<= qdim 0) (fx<= kvdim 0) (fx<= hdim 0)) #f
    (metal-resident-run-locked! (current-metal-resident-ctx) (* (+ qdim kvdim (if k-eq-v 0 kvdim)) hdim m)
      (lambda (ctx dev)
        (let* ((bwq (metal-resident-ensure-weight-buf! ctx wq)) (bwk (metal-resident-ensure-weight-buf! ctx wk))
               (bwv (if k-eq-v 0 (metal-resident-ensure-weight-buf! ctx wv)))
               (bx (metal-resident-ensure-slot! ctx 0 (fx* m hdim 4))) (bq (metal-resident-ensure-slot! ctx 1 (fx* m qdim 4)))
               (bk (metal-resident-ensure-slot! ctx 2 (fx* m kvdim 4))) (bv (if k-eq-v 0 (metal-resident-ensure-slot! ctx 3 (fx* m kvdim 4)))))
          (if (or (fx< bwq 0) (fx< bwk 0) (fx< bwv 0) (fx< bx 0) (fx< bq 0) (fx< bk 0) (fx< bv 0)) #f
            (let ((tape (metal-resident-ctx-tape-u8 ctx)) (pso (metal-resident-ctx-pso-gemm ctx)) (gm (metal-resident-ceil4 m)))
              (blind-gpu-dev-write-buf! dev bx 0 (metal-resident-pack-in! ctx xbs-vec m hdim) (fx* m hdim 4))
              (tape-pack-dispatch! GpuTapeOps. tape 0 0 pso (metal-resident-ceil4 qdim) gm 1 32 4 1
                (list (list 0 bwq 0) (list 1 bx 0) (list 2 bq 0)) (list (list 3 (u32s->u8v-le (list qdim hdim m 0)))))
              (tape-pack-dispatch! GpuTapeOps. tape 1 0 pso (metal-resident-ceil4 kvdim) gm 1 32 4 1
                (list (list 0 bwk 0) (list 1 bx 0) (list 2 bk 0)) (list (list 3 (u32s->u8v-le (list kvdim hdim m 0)))))
              (unless k-eq-v
                (tape-pack-dispatch! GpuTapeOps. tape 2 0 pso (metal-resident-ceil4 kvdim) gm 1 32 4 1
                  (list (list 0 bwv 0) (list 1 bx 0) (list 2 bv 0)) (list (list 3 (u32s->u8v-le (list kvdim hdim m 0))))))
              (and (metal-resident-submit-and-wait! ctx (if k-eq-v 2 3))
                   (begin
                     (metal-resident-read-out! ctx bq 1 q-v m qdim) (metal-resident-read-out! ctx bk 2 k-v m kvdim)
                     (if k-eq-v
                       (let plp ((p 0))
                         (when (##fx< p m)
                           (let ((kp (vector-ref k-v p)) (vp (vector-ref v-v p)))
                             (let clp ((i 0)) (when (##fx< i kvdim) (##f32vector-set! vp i (##f32vector-ref kp i)) (clp (##fx+ i 1)))))
                           (plp (##fx+ p 1))))
                       (metal-resident-read-out! ctx bv 3 v-v m kvdim))
                     (%mr-inc! *mr-gpu-dispatches*) (%mr-inc! *mr-fused-qkv-cbs*) #t)))))))))

(def (metal-resident-fused-ffn! wg (wg-off : :fixnum) wu (wu-off : :fixnum) wd (wd-off : :fixnum)
                                (act-kind : :fixnum) xbs-vec outs-vec (m : :fixnum) (fdim : :fixnum) (hdim : :fixnum)) => :boolean
  (if (or (not (f32vector? wg)) (not (f32vector? wu)) (not (f32vector? wd)) (fx<= m 0) (fx<= fdim 0) (fx<= hdim 0)) #f
    (metal-resident-run-locked! (current-metal-resident-ctx) (* 3 fdim hdim m)
      (lambda (ctx dev)
        (let* ((bwg (metal-resident-ensure-weight-buf! ctx wg)) (bwu (metal-resident-ensure-weight-buf! ctx wu))
               (bwd (metal-resident-ensure-weight-buf! ctx wd))
               (bx (metal-resident-ensure-slot! ctx 0 (fx* m hdim 4)))
               (ba (metal-resident-ensure-slot! ctx 4 (fx* m fdim 4)))
               (by (metal-resident-ensure-slot! ctx 1 (fx* m hdim 4))))
          (if (or (fx< bwg 0) (fx< bwu 0) (fx< bwd 0) (fx< bx 0) (fx< ba 0) (fx< by 0)) #f
            (let ((tape (metal-resident-ctx-tape-u8 ctx)) (gm (metal-resident-ceil4 m)))
              (blind-gpu-dev-write-buf! dev bx 0 (metal-resident-pack-in! ctx xbs-vec m hdim) (fx* m hdim 4))
              (tape-pack-dispatch! GpuTapeOps. tape 0 0 (metal-resident-ctx-pso-glu ctx) (metal-resident-ceil4 fdim) gm 1 32 4 1
                (list (list 0 bwg 0) (list 1 bwu 0) (list 2 bx 0) (list 3 ba 0))
                (list (list 4 (u32s->u8v-le (list fdim hdim m act-kind wg-off wu-off)))))
              (tape-pack-dispatch! GpuTapeOps. tape 1 0 (metal-resident-ctx-pso-gemm ctx) (metal-resident-ceil4 hdim) gm 1 32 4 1
                (list (list 0 bwd 0) (list 1 ba 0) (list 2 by 0))
                (list (list 3 (u32s->u8v-le (list hdim fdim m wd-off)))))
              (and (metal-resident-submit-and-wait! ctx 2)
                   (begin (metal-resident-read-out! ctx by 1 outs-vec m hdim)
                          (%mr-inc! *mr-gpu-dispatches*) (%mr-inc! *mr-fused-ffn-cbs*) #t)))))))))
