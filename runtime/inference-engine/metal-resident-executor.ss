;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Resident Metal UMA Dataplane Executor (`runtime/inference-engine/metal-resident-executor.ss`).
;;; Converges `"metal"` inference onto Apple Silicon Metal 3 UMA via the 13 blind GPU
;;; primitives (`CSRC_DIFF = 0`, `lib_slot = 0..3`, zero OS mutexes, zero raw shader strings).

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
        (only-in :tao3k/kontinuum/runtime/inference-engine/metal-resident-fp16-weights-ast
                 render-resident-fp16-weights-source)
        (only-in :tao3k/kontinuum/runtime/inference-engine/metal-resident-moe-ast
                 render-resident-moe-and-tiled-source)
        (only-in :tao3k/kontinuum/std/contracts/host-device-port-capability
                 host-wake-pipe-open host-wake-pipe-drain!
                 host-wake-pipe-wait-input! host-wake-pipe-close! host-device-foreign-handle?))

(export current-metal-resident-ctx current-resident-gpu-target-cuda? metal-resident-ctx?
        metal-resident-ctx-tape-u8 metal-resident-ctx-kv-tbl
        metal-resident-ctx-dev metal-resident-ctx-sbufs
        metal-resident-ctx-weight-tbl metal-resident-ctx-weight-f16-tbl
        metal-resident-ctx-pso-gemm metal-resident-ctx-pso-glu metal-resident-ctx-pso-rms
        metal-resident-ctx-pso-resadd metal-resident-ctx-pso-softcap
        metal-resident-ctx-pso-attn-prep metal-resident-ctx-pso-sdpa
        metal-resident-ctx-pso-gemm-f16 metal-resident-ctx-pso-glu-f16
        metal-resident-ctx-pso-argmax-top2 metal-resident-ctx-ext-psos
        metal-resident-roofline-mac-floor metal-resident-set-roofline-mac-floor!
        metal-resident-weight-dtype metal-resident-set-weight-dtype!
        metal-resident-register-kv-flush-hook!
        metal-resident-register-tape-invalidate-hook!
        metal-resident-telemetry-reset! metal-resident-telemetry-snapshot
        metal-resident-record-firewall-skip! metal-resident-record-superblock-telemetry!
        metal-resident-record-whole-model-telemetry!
        metal-resident-record-kv-deferred! metal-resident-record-kv-flush!
        metal-resident-record-bh-elided! metal-resident-record-fp16-dispatches!
        metal-resident-record-tape-hit! metal-resident-record-tape-miss!
        metal-resident-record-gpu-argmax! metal-resident-record-g9-telemetry!
        metal-resident-acquire-for-owner! metal-resident-reclaim-owner! metal-resident-release-owner!
        metal-resident-run-locked! metal-resident-run-locked-raw!
        metal-resident-retire-buf! metal-resident-ensure-tape!
        metal-resident-ensure-weight-buf! metal-resident-ensure-weight-f16-buf!
        metal-resident-ensure-slot! metal-resident-submit-tape-and-wait!
        metal-resident-pack-in! metal-resident-read-out! metal-resident-submit-and-wait!
        metal-resident-ceil4 metal-resident-matvec-batch! metal-resident-fused-qkv! metal-resident-fused-ffn!)

(declare (block) (standard-bindings) (extended-bindings))

(def current-metal-resident-ctx (make-parameter #f))
(def current-resident-gpu-target-cuda? (make-parameter (cond-expand (darwin #f) (else #t))))
(def *mr-roofline-mac-floor*    (make-atomic-fxbox 131072))
(def *mr-weight-dtype*          (make-atomic-box 'f32))
(def *mr-kv-flush-hook*         (make-atomic-box #f))
(def *mr-tape-inv-hook*         (make-atomic-box #f))

;; Compact lock-free telemetry counter bank (`35` `AtomicFxBox` slots).
(def +mr-tkeys+
  '#(gpu_dispatches fused_qkv_cbs fused_ffn_cbs gemm_cbs superblock_cbs chained_layer_cbs
     terminal_lm_cbs ssm_pre_cbs whole_model_1cb_waves gpu_sdpa_dispatches gpu_kv_hits
     gpu_kv_hydrations cbs_eliminated weight_cache_hits weight_cache_misses weight_upload_bytes
     roofline_cpu_skips firewall_cpu_skips reclaim_passes kv_sync_deferred kv_sync_flushes
     bh_readbacks_elided weight_f16_hits weight_f16_misses weight_f16_bytes fp16_gemm_dispatches
     tape_cache_hits tape_cache_misses tape_in_place_patches gpu_argmax_epilogues
     logit_readback_bytes_saved moe_1cb_waves moe_routed_dispatches
     argmax_2stage_dispatches prefill_m8_dispatches))

(def +mr-tboxes+
  (let* ((n (vector-length +mr-tkeys+)) (v (make-vector n #f)))
    (let lp ((i 0)) (when (fx< i n) (vector-set! v i (make-atomic-fxbox 0)) (lp (fx+ i 1)))) v))

(def (%mr-inc! (idx : :fixnum) (d : :fixnum := 1))
  (when (fx> d 0) (atomic-fxbox-fetch-add! (vector-ref +mr-tboxes+ idx) d (memory-order relaxed))))
(def (%mr-get (idx : :fixnum)) (atomic-fxbox-ref (vector-ref +mr-tboxes+ idx) (memory-order acquire)))

(def (metal-resident-roofline-mac-floor) => :fixnum (atomic-fxbox-ref *mr-roofline-mac-floor* (memory-order acquire)))
(def (metal-resident-set-roofline-mac-floor! (n : :fixnum)) => :void (atomic-fxbox-set! *mr-roofline-mac-floor* (fxmax 0 n) (memory-order release)) (void))
(def (metal-resident-weight-dtype) (atomic-box-ref *mr-weight-dtype* (memory-order acquire)))
(def (metal-resident-set-weight-dtype! dt) => :void (atomic-box-set! *mr-weight-dtype* (if (eq? dt 'f16) 'f16 'f32) (memory-order release)) (void))
(def (metal-resident-register-kv-flush-hook! fn) => :void (atomic-box-set! *mr-kv-flush-hook* (if (procedure? fn) fn #f) (memory-order release)) (void))
(def (metal-resident-register-tape-invalidate-hook! fn) => :void (atomic-box-set! *mr-tape-inv-hook* (if (procedure? fn) fn #f) (memory-order release)) (void))
(def (metal-resident-record-firewall-skip!) => :void (%mr-inc! 17) (void))
(def (metal-resident-record-kv-deferred! (n : :fixnum := 1)) => :void (%mr-inc! 19 n) (void))
(def (metal-resident-record-kv-flush! (n : :fixnum := 1)) => :void (%mr-inc! 20 n) (void))
(def (metal-resident-record-bh-elided! (n : :fixnum := 1)) => :void (%mr-inc! 21 n) (void))
(def (metal-resident-record-fp16-dispatches! (n : :fixnum := 1)) => :void (%mr-inc! 25 n) (void))
(def (metal-resident-record-tape-hit! (p : :fixnum)) => :void (%mr-inc! 26) (%mr-inc! 28 p) (void))
(def (metal-resident-record-tape-miss!) => :void (%mr-inc! 27) (void))
(def (metal-resident-record-gpu-argmax! (r : :fixnum) (bs : :fixnum)) => :void (%mr-inc! 29 r) (%mr-inc! 30 bs) (void))
(def (metal-resident-record-g9-telemetry! (mw : :fixnum) (md : :fixnum) (a2 : :fixnum) (m8 : :fixnum)) => :void
  (%mr-inc! 31 mw) (%mr-inc! 32 md) (%mr-inc! 33 a2) (%mr-inc! 34 m8) (void))
(def (metal-resident-record-superblock-telemetry! kind (elim : :fixnum)) => :void
  (%mr-inc! 0) (%mr-inc! 4) (%mr-inc! 12 elim)
  (cond ((eq? kind 'pre-qkv) (%mr-inc! 1)) ((eq? kind 'ssm-pre) (%mr-inc! 7))
        ((eq? kind 'chain-next) (%mr-inc! 5) (%mr-inc! 2) (%mr-inc! 1))
        ((eq? kind 'chain-lm) (%mr-inc! 6) (%mr-inc! 2))
        ((eq? kind 'dense-ffn) (%mr-inc! 2)) ((eq? kind 'final-lm) (%mr-inc! 6))) (void))
(def (metal-resident-record-whole-model-telemetry! (sdpa-n : :fixnum) (kv-hits : :fixnum)
                                                   (kv-hyds : :fixnum) (elim : :fixnum)) => :void
  (%mr-inc! 0) (%mr-inc! 4) (%mr-inc! 8) (%mr-inc! 9 sdpa-n) (%mr-inc! 10 kv-hits)
  (%mr-inc! 11 kv-hyds) (%mr-inc! 12 elim) (void))
(def (metal-resident-telemetry-reset!) => :void
  (let lp ((i 0))
    (when (fx< i (vector-length +mr-tboxes+))
      (atomic-fxbox-set! (vector-ref +mr-tboxes+ i) 0 (memory-order release)) (lp (fx+ i 1)))) (void))
(def (metal-resident-telemetry-snapshot)
  (let lp ((i (fx- (vector-length +mr-tkeys+) 1))
           (acc (list (cons 'roofline_mac_floor (metal-resident-roofline-mac-floor)))))
    (if (fx< i 0) acc (lp (fx- i 1) (cons (cons (vector-ref +mr-tkeys+ i) (%mr-get i)) acc)))))
(def +mr-src-caches+
  (let ((v (make-vector 8 #f)))
    (let lp ((i 0)) (when (fx< i 8) (vector-set! v i (make-atomic-box #f)) (lp (fx+ i 1)))) v))
(def +mr-ext-knames+
  '#("kont_res_moe_topk_route_f32" "kont_res_moe_routed_glu_f32" "kont_res_moe_routed_glu_f16w_f32"
     "kont_res_moe_routed_down_accum_f32" "kont_res_moe_routed_down_accum_f16w_f32"
     "kont_res_argmax_top2_part_f32" "kont_res_argmax_top2_merge_f32"
     "kont_res_gemm_m8_f32" "kont_res_gemm_m8_f16w_f32"))
(def (%mr-cached-src! (slot : :fixnum) fn)
  (let* ((cuda? (and (current-resident-gpu-target-cuda?) #t))
         (box   (vector-ref +mr-src-caches+ (fx+ (if cuda? 4 0) slot))))
    (or (atomic-box-ref box (memory-order acquire))
        (let ((s (fn cuda?))) (atomic-box-set! box s (memory-order release)) s))))

;; Scratch slots: 0=X, 1=Y0/Q/Logits, 2=Y1/K, 3=Y2/V, 4=Act, 5=H(resident), 6=O, 7=Y3/AO.
(defstruct metal-resident-ctx
  (gate closed-box dev wake-idev wake-dbuf
   pso-gemm pso-glu pso-rms pso-resadd pso-softcap pso-attn-prep pso-sdpa
   pso-cast-f16 pso-gemm-f16 pso-glu-f16 pso-argmax-top2 ext-psos
   weight-tbl weight-f16-tbl kv-tbl tape-u8 cast-tape sbufs scaps hvecs)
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
          (let* ((l0 (blind-gpu-dev-load-library! dev 0 (%mr-cached-src! 0 render-resident-uma-kernels-source) 0))
                 (l1 (and (fx>= l0 0) (blind-gpu-dev-load-library! dev 1 (%mr-cached-src! 1 render-resident-attention-kernels-source) 0)))
                 (l2 (and l1 (fx>= l1 0) (blind-gpu-dev-load-library! dev 2 (%mr-cached-src! 2 render-resident-fp16-weights-source) 0)))
                 (l3 (and l2 (fx>= l2 0) (blind-gpu-dev-load-library! dev 3 (%mr-cached-src! 3 render-resident-moe-and-tiled-source) 0)))
                 (res (lambda (ok s nm) (and (fixnum? ok) (fx>= ok 0) (blind-gpu-dev-resolve-pso! dev s nm 0 0 0 0))))
                 (pg (res l3 0 "kont_res_gemm_f32")) (pglu (res pg 0 "kont_res_fused_glu_act_f32"))
                 (prms (res pglu 0 "kont_res_rmsnorm_f32")) (pres (res prms 0 "kont_res_resadd_f32"))
                 (pcap (res pres 0 "kont_res_softcap_f32")) (papr (res pcap 1 "kont_res_qk_norm_rope_kv_append_f32"))
                 (psdp (res papr 1 "kont_res_online_sdpa_f32")) (pc16 (res psdp 2 "kont_res_cast_f32_to_f16"))
                 (pg16 (res pc16 2 "kont_res_gemm_f16w_f32")) (pl16 (res pg16 2 "kont_res_fused_glu_act_f16w_f32"))
                 (parg (res pl16 2 "kont_res_argmax_top2_f32"))
                 (epsos (and (fixnum? parg) (fx>= parg 0)
                             (let ((v (make-s32vector 9 -1)))
                               (let lp ((i 0))
                                 (if (fx>= i 9) v
                                   (let ((p (blind-gpu-dev-resolve-pso! dev 3 (vector-ref +mr-ext-knames+ i) 0 0 0 0)))
                                     (and (fixnum? p) (fx>= p 0) (begin (s32vector-set! v i p) (lp (fx+ i 1)))))))))))
            (if epsos
              (let-values (((idev dbuf) (%mr-attach-wake-pipe! dev)))
                (make-metal-resident-ctx
                  (make-completion-fifo-gate 'metal-resident-ctx) (make-atomic-fxbox 0)
                  dev idev dbuf pg pglu prms pres pcap papr psdp pc16 pg16 pl16 parg epsos
                  (make-hash-table-eq) (make-hash-table-eq) (make-hash-table-eq)
                  (make-u8vector 4096 0) (make-u8vector 256 0)
                  (make-s32vector 8 -1) (make-s32vector 8 0) (make-vector 6 #f)))
              (begin (blind-gpu-dev-close! dev) #f))))))))

(def (metal-resident-acquire-for-owner! owner)
  (let ((hit (concurrent-table-ref +mr-owner-table+ owner #f)))
    (if (and (metal-resident-ctx? hit) (fx= (atomic-fxbox-ref (metal-resident-ctx-closed-box hit) (memory-order acquire)) 0)) hit
      (let ((fresh (%mr-create-ctx!))) (when fresh (concurrent-table-set! +mr-owner-table+ owner fresh)) fresh))))
(def (metal-resident-retire-buf! dev bid)
  (when (and dev (fixnum? bid) (fx>= bid 0)) (blind-gpu-dev-alloc-buf! dev 0 bid)))
(def (%mr-invoke-kv-flush-locked! ctx dev)
  (let ((fn (atomic-box-ref *mr-kv-flush-hook* (memory-order acquire)))
        (tf (atomic-box-ref *mr-tape-inv-hook* (memory-order acquire))))
    (when (procedure? tf) (tf ctx)) (when (procedure? fn) (fn ctx dev))))
(def (%mr-clear-tbl! dev tbl two?)
  (hash-for-each (lambda (_k e) (when (vector? e) (metal-resident-retire-buf! dev (vector-ref e 0)) (when two? (metal-resident-retire-buf! dev (vector-ref e 1))))) tbl)
  (hash-clear! tbl))
(def (metal-resident-reclaim-owner! owner)
  (let ((ctx (concurrent-table-ref +mr-owner-table+ owner #f)))
    (when (metal-resident-ctx? ctx)
      (with-completion-fifo-gate (metal-resident-ctx-gate ctx)
        (when (fx= (atomic-fxbox-ref (metal-resident-ctx-closed-box ctx) (memory-order acquire)) 0)
          (let ((dev (metal-resident-ctx-dev ctx)))
            (%mr-invoke-kv-flush-locked! ctx dev) (%mr-clear-tbl! dev (metal-resident-ctx-weight-tbl ctx) #f)
            (%mr-clear-tbl! dev (metal-resident-ctx-weight-f16-tbl ctx) #f) (%mr-clear-tbl! dev (metal-resident-ctx-kv-tbl ctx) #t))
          (%mr-inc! 18))))) (void))
(def (metal-resident-release-owner! owner)
  (let ((ctx (concurrent-table-ref +mr-owner-table+ owner #f)))
    (when (metal-resident-ctx? ctx)
      (concurrent-table-delete! +mr-owner-table+ owner)
      (with-completion-fifo-gate (metal-resident-ctx-gate ctx)
        (when (fx= (atomic-fxbox-compare-and-swap! (metal-resident-ctx-closed-box ctx) 0 1 (memory-order acquire-release)) 0)
          (let ((dev (metal-resident-ctx-dev ctx)) (idev (metal-resident-ctx-wake-idev ctx)))
            (%mr-invoke-kv-flush-locked! ctx dev) (hash-clear! (metal-resident-ctx-weight-tbl ctx))
            (hash-clear! (metal-resident-ctx-weight-f16-tbl ctx)) (hash-clear! (metal-resident-ctx-kv-tbl ctx))
            (when idev
              (with-catch (lambda (_e) (void))
                (lambda () (blind-gpu-dev-bind-file-range! dev "" #xFFFFFFFF (bitwise-ior #x0200000000000000 3)) (host-wake-pipe-close! idev))))
            (blind-gpu-dev-close! dev) (set! (metal-resident-ctx-dev ctx) #f) (set! (metal-resident-ctx-wake-idev ctx) #f)))))) (void))

(def (metal-resident-ensure-tape! ctx (need-recs : :fixnum)) => :u8vector
  (let* ((nb (fxmax 4096 (fx* need-recs 256))) (cur (metal-resident-ctx-tape-u8 ctx)))
    (if (fx>= (u8vector-length cur) nb) cur
      (let ((nv (make-u8vector nb 0))) (set! (metal-resident-ctx-tape-u8 ctx) nv) nv))))

(def (metal-resident-ensure-weight-buf! ctx (w : :f32vector))
  (let* ((wt (metal-resident-ctx-weight-tbl ctx)) (len (f32vector-length w)) (hit (hash-get wt w)))
    (if (and (vector? hit) (fx= (vector-ref hit 1) len))
      (begin (%mr-inc! 13) (vector-ref hit 0))
      (let* ((dev (metal-resident-ctx-dev ctx)) (nb (fx* len 4)) (bid (blind-gpu-dev-alloc-buf! dev nb 0)))
        (if (fx< bid 0) -1
          (if (fx< (blind-gpu-dev-write-buf! dev bid 0 w nb) 0)
            (begin (metal-resident-retire-buf! dev bid) -1)
            (begin
              (when (vector? hit) (metal-resident-retire-buf! dev (vector-ref hit 0)))
              (hash-put! wt w (vector bid len))
              (%mr-inc! 14) (%mr-inc! 15 nb) bid)))))))

(def (metal-resident-submit-tape-and-wait! ctx tape (n-disp : :fixnum)) => :boolean
  (let* ((dev (metal-resident-ctx-dev ctx))
         (tk  (blind-gpu-dev-submit-tape! dev tape n-disp)))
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

(def (metal-resident-submit-and-wait! ctx (n-disp : :fixnum)) => :boolean
  (metal-resident-submit-tape-and-wait! ctx (metal-resident-ctx-tape-u8 ctx) n-disp))

;; On-device `f32 -> f16` (`ushort`) weight compression (`2x` lower UMA bytes, uses isolated `cast-tape`).
(def (metal-resident-ensure-weight-f16-buf! ctx (w : :f32vector))
  (let* ((w16 (metal-resident-ctx-weight-f16-tbl ctx)) (len (f32vector-length w)) (hit (hash-get w16 w)))
    (if (and (vector? hit) (fx= (vector-ref hit 1) len))
      (begin (%mr-inc! 22) (%mr-inc! 13) (vector-ref hit 0))
      (let* ((dev  (metal-resident-ctx-dev ctx))
             (nb32 (fx* len 4)) (nb16 (fx* len 2))
             (b16  (blind-gpu-dev-alloc-buf! dev nb16 0))
             (bstg (if (fx>= b16 0) (blind-gpu-dev-alloc-buf! dev nb32 0) -1)))
        (if (or (fx< b16 0) (fx< bstg 0))
          (begin (when (fx>= b16 0) (metal-resident-retire-buf! dev b16)) -1)
          (let ((ok?
                  (and (fx>= (blind-gpu-dev-write-buf! dev bstg 0 w nb32) 0)
                       (let ((ct (metal-resident-ctx-cast-tape ctx)))
                         (tape-pack-dispatch! GpuTapeOps. ct 0 0 (metal-resident-ctx-pso-cast-f16 ctx)
                           (fxquotient (fx+ len 127) 128) 1 1 128 1 1
                           (list (list 0 bstg 0) (list 1 b16 0))
                           (list (list 2 (u32s->u8v-le (list len 0)))))
                         (metal-resident-submit-tape-and-wait! ctx ct 1)))))
            (metal-resident-retire-buf! dev bstg)
            (if (not ok?)
              (begin (metal-resident-retire-buf! dev b16) -1)
              (begin
                (when (vector? hit) (metal-resident-retire-buf! dev (vector-ref hit 0)))
                (hash-put! w16 w (vector b16 len))
                (%mr-inc! 23) (%mr-inc! 24 nb16) (%mr-inc! 14) (%mr-inc! 15 nb16) b16))))))))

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
          (plp (##fx+ p 1)))) dst)))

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

(def (metal-resident-ceil4 (n : :fixnum)) => :fixnum (fxquotient (fx+ n 3) 4))
(def (metal-resident-run-locked-raw! ctx fn) => :boolean
  (if (not (metal-resident-ctx? ctx)) #f
    (if (with-completion-fifo-gate (metal-resident-ctx-gate ctx)
          (if (not (fx= (atomic-fxbox-ref (metal-resident-ctx-closed-box ctx) (memory-order acquire)) 0))
            #f (fn ctx (metal-resident-ctx-dev ctx)))) #t #f)))
(def (metal-resident-run-locked! ctx macs fn) => :boolean
  (if (not (metal-resident-ctx? ctx)) #f
    (if (< macs (metal-resident-roofline-mac-floor)) (begin (%mr-inc! 16) #f)
      (metal-resident-run-locked-raw! ctx fn))))
(def (%mr-pack-gemm! tape rec pso bw bx by rows cols m woff)
  (tape-pack-dispatch! GpuTapeOps. tape rec 0 pso (metal-resident-ceil4 rows) (metal-resident-ceil4 m) 1 32 4 1
    (list (list 0 bw 0) (list 1 bx 0) (list 2 by 0)) (list (list 3 (u32s->u8v-le (list rows cols m woff))))))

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
              (%mr-pack-gemm! (metal-resident-ctx-tape-u8 ctx) 0 (metal-resident-ctx-pso-gemm ctx) bw bx by rows cols m w-off)
              (and (metal-resident-submit-and-wait! ctx 1)
                   (begin (metal-resident-read-out! ctx by 1 outs-vec m rows) (%mr-inc! 0) (%mr-inc! 3) #t)))))))))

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
            (let ((tape (metal-resident-ctx-tape-u8 ctx)) (pso (metal-resident-ctx-pso-gemm ctx)))
              (blind-gpu-dev-write-buf! dev bx 0 (metal-resident-pack-in! ctx xbs-vec m hdim) (fx* m hdim 4))
              (%mr-pack-gemm! tape 0 pso bwq bx bq qdim hdim m 0)
              (%mr-pack-gemm! tape 1 pso bwk bx bk kvdim hdim m 0)
              (unless k-eq-v (%mr-pack-gemm! tape 2 pso bwv bx bv kvdim hdim m 0))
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
                     (%mr-inc! 0) (%mr-inc! 1) #t)))))))))
(def (metal-resident-fused-ffn! wg (wg-off : :fixnum) wu (wu-off : :fixnum) wd (wd-off : :fixnum)
                                (act-kind : :fixnum) xbs-vec outs-vec (m : :fixnum) (fdim : :fixnum) (hdim : :fixnum)) => :boolean
  (if (or (not (f32vector? wg)) (not (f32vector? wu)) (not (f32vector? wd)) (fx<= m 0) (fx<= fdim 0) (fx<= hdim 0)) #f
    (metal-resident-run-locked! (current-metal-resident-ctx) (* 3 fdim hdim m)
      (lambda (ctx dev)
        (let* ((bwg (metal-resident-ensure-weight-buf! ctx wg)) (bwu (metal-resident-ensure-weight-buf! ctx wu))
               (bwd (metal-resident-ensure-weight-buf! ctx wd))
               (bx (metal-resident-ensure-slot! ctx 0 (fx* m hdim 4))) (ba (metal-resident-ensure-slot! ctx 4 (fx* m fdim 4)))
               (by (metal-resident-ensure-slot! ctx 1 (fx* m hdim 4))))
          (if (or (fx< bwg 0) (fx< bwu 0) (fx< bwd 0) (fx< bx 0) (fx< ba 0) (fx< by 0)) #f
            (let ((tape (metal-resident-ctx-tape-u8 ctx)))
              (blind-gpu-dev-write-buf! dev bx 0 (metal-resident-pack-in! ctx xbs-vec m hdim) (fx* m hdim 4))
              (tape-pack-dispatch! GpuTapeOps. tape 0 0 (metal-resident-ctx-pso-glu ctx) (metal-resident-ceil4 fdim) (metal-resident-ceil4 m) 1 32 4 1
                (list (list 0 bwg 0) (list 1 bwu 0) (list 2 bx 0) (list 3 ba 0))
                (list (list 4 (u32s->u8v-le (list fdim hdim m act-kind wg-off wu-off)))))
              (%mr-pack-gemm! tape 1 (metal-resident-ctx-pso-gemm ctx) bwd ba by hdim fdim m wd-off)
              (and (metal-resident-submit-and-wait! ctx 2)
                   (begin (metal-resident-read-out! ctx by 1 outs-vec m hdim) (%mr-inc! 0) (%mr-inc! 2) #t)))))))))
