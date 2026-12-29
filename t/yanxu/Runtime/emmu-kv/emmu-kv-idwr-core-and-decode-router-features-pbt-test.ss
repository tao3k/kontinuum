;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-based verification for the five converged runtime Yuanxu Features:
;;;   1. `(emmu-kv +predictive-pager)`
;;;   2. `(emmu-kv +spectral-basis)`
;;;   3. `(emmu-kv +tensor-abi)`
;;;   4. `(decode +dense-router)`
;;;   5. `(decode +expert-planner)`

(import :std/sync/atomic :std/test
        :std/vector/u8vector
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/emmu-kv/features/predictive-pager/types
        :tao3k/kontinuum/runtime/emmu-kv/features/predictive-pager/pager
        :tao3k/kontinuum/runtime/emmu-kv/features/predictive-pager/objects
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/predictive-pager/interface pp.)
        :tao3k/kontinuum/runtime/emmu-kv/features/spectral-basis/types
        :tao3k/kontinuum/runtime/emmu-kv/features/spectral-basis/basis
        :tao3k/kontinuum/runtime/emmu-kv/features/spectral-basis/objects
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/spectral-basis/interface sb.)
        :tao3k/kontinuum/runtime/emmu-kv/features/tensor-abi/types
        :tao3k/kontinuum/runtime/emmu-kv/features/tensor-abi/abi
        :tao3k/kontinuum/runtime/emmu-kv/features/tensor-abi/objects
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/tensor-abi/interface tabi.)
        :tao3k/kontinuum/runtime/wavefront/features/dense-router/types
        :tao3k/kontinuum/runtime/wavefront/features/dense-router/router
        :tao3k/kontinuum/runtime/wavefront/features/dense-router/objects
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/dense-router/interface dr.)
        :tao3k/kontinuum/runtime/wavefront/features/expert-planner/types
        :tao3k/kontinuum/runtime/wavefront/features/expert-planner/planner
        :tao3k/kontinuum/runtime/wavefront/features/expert-planner/objects
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/expert-planner/interface ep.))

(export emmu-kv-idwr-core-and-decode-router-features-pbt-test)

(def (%max-ortho-err vr R H)
  (let ((mx 0.0))
    (let lp-i ((i 0))
      (when (fx< i R)
        (let lp-j ((j 0))
          (when (fx< j R)
            (let ((dot (let lp-k ((k 0) (s 0.0))
                         (if (fx< k H)
                           (lp-k (fx+ k 1)
                                 (fl+ s (fl* (f32vector-ref vr (fx+ (fx* i H) k))
                                             (f32vector-ref vr (fx+ (fx* j H) k)))))
                           s)))
                  (target (if (fx= i j) 1.0 0.0)))
              (let ((err (flabs (fl- dot target))))
                (when (fl> err mx) (set! mx err))))
            (lp-j (fx+ j 1))))
        (lp-i (fx+ i 1))))
    mx))

(def (%write-temp-safetensors! path json-str payload-bytes)
  (let* ((hdr-u8 (string->utf8 json-str))
         (hlen   (u8vector-length hdr-u8))
         (buf    (make-u8vector (+ 8 hlen payload-bytes) 0)))
    (u8vector-u64-native-set! buf 0 hlen)
    (let lp ((i 0))
      (when (fx< i hlen)
        (u8vector-set! buf (fx+ 8 i) (u8vector-ref hdr-u8 i))
        (lp (fx+ i 1))))
    (call-with-output-file path (lambda (p) (write-subu8vector buf 0 (u8vector-length buf) p)))))

(def emmu-kv-idwr-core-and-decode-router-features-pbt-test
  (test-suite "emmu-kv-idwr-core-and-decode-router-features-pbt-test"
    (test-case "emmu-kv +predictive-pager feature contract, interface and fail-closed guards"
      (check (equal? (.@ pp.Feature requires) '(emmu-kv/bitplane-pager)) => #t)
      (check (eq? (.@ EmmuKvPredictivePagerExports feature) 'emmu-kv-predictive-pager) => #t)
      (let ((iface (.@ EmmuKvPredictivePagerExports predictive-pager-iface)))
        (check (PredictivePagerIface? iface) => #t)
        (check (PredictivePagerIface-contract-admitted?
                 iface 0 2 100.0 8 90.0 0 16 16 0.0 0) => #t)
        (check (PredictivePagerIface-contract-admitted?
                 iface 0 0 100.0 8 90.0 0 16 16 0.0 0) => #f)
        (check (with-catch (lambda (_) 'rejected)
                 (lambda ()
                   (PredictivePagerIface-benchmark! iface #f (make-u32vector 4 0) 4 1 1)))
               => 'rejected)))

    (test-case "emmu-kv +spectral-basis feature contract and orthonormal basis synthesis"
      (check (equal? (.@ sb.Feature requires) '(emmu-kv/gguf-tensor-index)) => #t)
      (check (eq? (.@ EmmuKvSpectralBasisExports feature) 'emmu-kv-spectral-basis) => #t)
      (let* ((iface (.@ EmmuKvSpectralBasisExports spectral-basis-iface))
             (H     32)
             (N     12)
             (R     4)
             (ctx   (make-f32vector (* N H) 0.0)))
        (check (SpectralBasisIface? iface) => #t)
        (let lp ((t 0))
          (when (fx< t N)
            (let lp-h ((h 0))
              (when (fx< h H)
                (f32vector-set! ctx (fx+ (fx* t H) h)
                                (sin (* 0.37 (+ (* t 3) h 1))))
                (lp-h (fx+ h 1))))
            (lp (fx+ t 1))))
        (let* ((sb-obj (SpectralBasisIface-build-basis-only! iface ctx N H R))
               (vr     (.@ sb-obj vr-f32))
               (err    (%max-ortho-err vr R H)))
          (check (= (.@ sb-obj rank-r) R) => #t)
          (check (= (.@ sb-obj hidden-dim) H) => #t)
          (check (< err 1e-4) => #t)
          (SpectralBasisIface-close! iface sb-obj)
          (check (atomic-box-ref (.@ sb-obj handle-box)) => #f))))

    (test-case "emmu-kv +tensor-abi feature contract, platform catalog, config wire and safetensors header"
      (check (equal? (.@ tabi.Feature requires) '()) => #t)
      (check (eq? (.@ EmmuKvTensorAbiExports feature) 'emmu-kv-tensor-abi) => #t)
      (let ((iface (.@ EmmuKvTensorAbiExports tensor-abi-iface)))
        (check (TensorAbiIface? iface) => #t)
        (check (> (TensorAbiIface-platform-backend-id-from-name iface "metal") 0) => #t)
        (check (string? (TensorAbiIface-platform-backend-vendor iface "metal")) => #t)
        (check (string? (TensorAbiIface-platform-backend-runtime-api iface "metal")) => #t)
        (let ((cfg-json "{\"model_type\":\"qwen4_moe\",\"num_hidden_layers\":4,\"hidden_size\":2048,\"hc_lowrank\":128,\"num_attention_heads\":16,\"num_key_value_heads\":4,\"head_dim\":128,\"linear_num_key_heads\":16,\"linear_num_value_heads\":32,\"linear_key_head_dim\":128,\"vocab_size\":151936,\"moe_intermediate_size\":512,\"shared_expert_intermediate_size\":512,\"num_experts\":64,\"num_experts_per_tok\":8,\"rms_norm_eps\":1e-6,\"rope_theta\":1000000.0}"))
          (let-values (((u32vec eos-id ple-seed rms-eps rope-theta layer-u8 n-layers)
                        (TensorAbiIface-qwen-config-parse->wire iface cfg-json)))
            (check (u32vector? u32vec) => #t)
            (check (= (u32vector-length u32vec) 25) => #t)
            (check (= n-layers 4) => #t)
            (check (u8vector? layer-u8) => #t)
            (check (> eos-id 0) => #t)
            (check (>= ple-seed 0) => #t)
            (check (> rms-eps 0.0) => #t)
            (check (> rope-theta 0.0) => #t)))
        (let ((tmp "/tmp/kontinuum-tensor-abi-pbt-test.safetensors"))
          (unwind-protect
            (begin
              (%write-temp-safetensors!
                tmp
                "{\"w0\":{\"dtype\":\"F32\",\"shape\":[2,4],\"data_offsets\":[0,32]}}"
                32)
              (let-values (((base-off hdr) (TensorAbiIface-safetensors-read-header iface tmp)))
                (check (hash-table? hdr) => #t)
                (check (> base-off 8) => #t)
                (check (hash-key? hdr "w0") => #t)))
            (when (file-exists? tmp) (delete-file tmp))))))

    (test-case "decode +dense-router feature contract, interface and fail-closed lifecycle"
      (check (equal? (.@ dr.Feature requires) '()) => #t)
      (check (eq? (.@ DecodeDenseRouterExports feature) 'decode-dense-router) => #t)
      (let ((iface (.@ DecodeDenseRouterExports dense-router-iface)))
        (check (DenseRouterIface? iface) => #t)
        (check (idwr-zc-dense-router-admitted? 0 600 20 20 40 1 128 1 0) => #t)
        (check (idwr-zc-dense-router-admitted? 1024 600 20 20 40 1 128 1 1) => #f)
        (let ((closed-dr (.@ DecodeDenseRouterExports ZeroCopyDenseRouter.)))
          (check (with-catch (lambda (_) 'closed)
                   (lambda ()
                     (DenseRouterIface-run-all! iface closed-dr (make-f32vector 16 0.0) 1 2)))
                 => 'closed))))

    (test-case "decode +expert-planner feature contract, wavefront planning and SpineRing invariants"
      (check (equal? (.@ ep.Feature requires) '()) => #t)
      (check (eq? (.@ DecodeExpertPlannerExports feature) 'decode-expert-planner) => #t)
      (let* ((iface   (.@ DecodeExpertPlannerExports expert-planner-iface))
             (L       2)
             (W       4)
             (K       8)
             (spines  (vector (u32vector 1 2 3 4) (u32vector 5 6 7 8)))
             (eids    (make-u32vector (* L W K) 0))
             (wts     (make-f32vector (* L W K) 0.125)))
        (check (ExpertPlannerIface? iface) => #t)
        (let lp-l ((l 0))
          (when (fx< l L)
            (let lp-w ((w 0))
              (when (fx< w W)
                (let lp-k ((k 0))
                  (when (fx< k K)
                    (let ((idx (fx+ (fx* l (fx* W K)) (fx+ (fx* w K) k))))
                      (u32vector-set! eids idx (fx+ 1 k))
                      (f32vector-set! wts idx (if (fx< k 4) 0.22 0.03)))
                    (lp-k (fx+ k 1))))
                (lp-w (fx+ w 1))))
            (lp-l (fx+ l 1))))
        (let-values (((meta pids pwts pruned sp cd max-alpha plan-us)
                      (ExpertPlannerIface-plan-wavefront-all! iface L W spines eids wts)))
          (check (u32vector? meta) => #t)
          (check (u32vector? pids) => #t)
          (check (f32vector? pwts) => #t)
          (check (>= sp 0) => #t)
          (check (>= cd 0) => #t)
          (check (>= pruned 0) => #t)
          (check (fl>= max-alpha 1.0) => #t)
          (check (fl>= plan-us 0.0) => #t))
        ;; SpineRing AnchorFloor + hysteresis cooldown + emergency migration
        (let ((sr (ExpertPlannerIface-make-spine-ring iface 2 spines)))
          (check (= (u32vector-ref (ExpertPlannerIface-spine-ring-layer-eids iface sr 0) 0) 1) => #t)
          ;; Record 3 waves favoring expert 42 (cooldown is 4 -> skipped at epoch 3)
          (let ((wave (u32vector 42 42 42 42)))
            (ExpertPlannerIface-spine-ring-record-wave! iface sr 0 wave 4)
            (ExpertPlannerIface-spine-ring-record-wave! iface sr 0 wave 4)
            (ExpertPlannerIface-spine-ring-record-wave! iface sr 0 wave 4)
            (check (ExpertPlannerIface-spine-ring-propose-migration! iface sr 0 42 #f) => #f)
            ;; 4th wave satisfies cooldown -> migration admitted into slot >= anchor-slots (1)
            (ExpertPlannerIface-spine-ring-record-wave! iface sr 0 wave 4)
            (let ((mig (ExpertPlannerIface-spine-ring-propose-migration! iface sr 0 42 #f)))
              (check (pair? mig) => #t)
              (check (>= (car mig) 1) => #t)
              (check (= (cdr mig) 42) => #t)
              ;; Anchor slot 0 remains immutable
              (check (= (u32vector-ref (ExpertPlannerIface-spine-ring-layer-eids iface sr 0) 0) 1) => #t)))
          (let-values (((ep migs skips) (ExpertPlannerIface-spine-ring-stats iface sr)))
            (check (= ep 4) => #t)
            (check (= migs 1) => #t)
            (check (= skips 1) => #t)))))

    (test-case "zero server forwarding shims remain for converged idwr-mesh features"
      (for-each
        (lambda (rel)
          (check (file-exists? rel) => #f))
        '("server/http-plane/features/cluster-gateway/predictive-pager.ss"
          "server/http-plane/features/cluster-gateway/spectral-basis.ss"
          "server/http-plane/features/cluster-gateway/scheme-tensor-abi.ss"
          "server/http-plane/features/cluster-gateway/zerocopy-dense-router.ss"
          "server/http-plane/features/cluster-gateway/scheme-expert-planner.ss")))))
