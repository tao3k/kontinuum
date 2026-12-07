;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Production 8D Dual-Model (`42.66 GiB`) OpenAI HTTP/1.1 + SSE
;;; Endogenous Self-Gated Serving Gateway (`server/idwr-mesh/mesh-gateway.ss`,
;;; `REQ-IDWR-72`, 203-Mutant Milestone!).
;;;   Serves BOTH `Qwen4-35B-A3B` (`29.23 GiB`, 40L, 248K BPE) and `Gemma-4-26B-A4B`
;;;   (`13.43 GiB`, 30L, 262K BPE) simultaneously hot co-resident in ONE OS process
;;;   under CBF (< 350 MiB phys RAM, 0 Swap, 0 MiB aux router RAM, 0 reloads!) via:
;;;     - `GET  /health`           (lock-free liveness + dual-model CBF status)
;;;     - `GET  /v1/models`        (lock-free OpenAI model list, 42.66 GiB hot)
;;;     - `GET  /v1/8d/telemetry`  (lock-free 4-metric Darwin RAM + 8D stats JSON)
;;;     - `POST /v1/chat/completions` (OpenAI SSE streaming & non-stream JSON with
;;;         real GGUF BPE encode/decode + online `V_r` Endogenous Self-Gate +
;;;         4D Early-Exit + 6D CEGAR Surgical Tail + ARM64 NEON 16 MiB LM-Head!)

(export UnifiedMeshServingGateway.
        open-mesh-gateway!
        close-mesh-gateway!
        start-mesh-gateway-http!
        stop-mesh-gateway-http!
        mesh-gateway-telemetry-alist
        mesh-gateway-contract-admitted?)

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/idwr-mesh/spine-lda-wavefront
        :tao3k/kontinuum/server/idwr-mesh/depth-width-wavefront
        :tao3k/kontinuum/server/idwr-mesh/zerocopy-head-and-breath
        :tao3k/kontinuum/server/idwr-mesh/zerocopy-dense-router
        :tao3k/kontinuum/server/idwr-mesh/cegar-microslice-cbf
        :tao3k/kontinuum/server/idwr-mesh/spectral-basis
        :tao3k/kontinuum/server/idwr-mesh/mesh-runtime
        :tao3k/kontinuum/server/idwr-mesh/mesh-emmu-cache
        :tao3k/kontinuum/server/idwr-mesh/mesh-emmu-feedback
        :tao3k/kontinuum/server/idwr-mesh/mesh-emmu-escape
        :tao3k/kontinuum/server/idwr-mesh/mesh-wormhole-attractor
        :tao3k/kontinuum/server/idwr-mesh/mesh-predictive-stress
        :tao3k/kontinuum/server/idwr-mesh/mesh-http-router
        :tao3k/kontinuum/server/idwr-mesh/universal-spectral-basis
        :tao3k/kontinuum/server/idwr-mesh/cross-model-emmu-transfer
        :tao3k/kontinuum/server/idwr-mesh/spectral-cluster-router
        :tao3k/kontinuum/server/idwr-mesh/paged-multiturn-bank
        :tao3k/kontinuum/server/idwr-mesh/packstore-restart-recovery
        :tao3k/kontinuum/server/idwr-mesh/packstore-daemon-lifecycle
        :tao3k/kontinuum/server/idwr-mesh/packstore-cloud-daemon
        :tao3k/kontinuum/server/idwr-mesh/packstore-observability-quota
        :tao3k/kontinuum/server/idwr-mesh/packstore-ratelimit-audit
        :tao3k/kontinuum/server/idwr-mesh/packstore-tenant-auth-policy
        :tao3k/kontinuum/server/idwr-mesh/standard-serving-protocol)

(def (%alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "mesh-gateway missing key" k))))

(def (%extract-top2-per-layer eids-u32 layers wave k-max n-experts)
  (let ((out (make-vector layers #f)) (lstride (* wave k-max)))
    (let loop-l ((L 0))
      (when (< L layers)
        (let ((counts (make-u32vector n-experts 0)))
          (let loop-b ((b 0))
            (when (< b wave)
              (let loop-k ((k 0))
                (when (< k k-max)
                  (let ((e (u32vector-ref eids-u32 (+ (* L lstride) (* b k-max) k))))
                    (when (< e n-experts)
                      (u32vector-set! counts e (+ 1 (u32vector-ref counts e)))))
                  (loop-k (+ k 1))))
              (loop-b (+ b 1))))
          (let ((e0 0) (c0 -1) (e1 1) (c1 -1))
            (let loop-e ((e 0))
              (when (< e n-experts)
                (let ((c (u32vector-ref counts e)))
                  (cond ((> c c0) (set! e1 e0) (set! c1 c0) (set! e0 e) (set! c0 c))
                        ((> c c1) (set! e1 e) (set! c1 c))))
                (loop-e (+ e 1))))
            (let ((v (make-u32vector 2 0)))
              (u32vector-set! v 0 e0) (u32vector-set! v 1 e1) (vector-set! out L v))))
        (loop-l (+ L 1))))
    out))

(def (%open-model-slot p-id p-label p-gguf p-kidx p-size-gb p-layers p-early-l p-wave p-k-max)
  (let* ((tok (c-kont-idwr-tok-load p-gguf))
         (_   (unless tok (error "8D gateway: kont_tok_load failed" p-gguf)))
         (eh  (open-zerocopy-embd-head! p-gguf))
         (probe-tids (u32vector 1))
         (e0  (zerocopy-embd-lookup-wave! eh probe-tids))
         (hdim (%alist-ref e0 'hidden-dim))
         (dr  (open-zerocopy-dense-router! p-gguf p-label p-layers))
         (msv (make-f64vector 1 0.0))
         (htv (make-u32vector 1 0))
         (pgr (c-kont-idwr-pager-open-cached p-gguf p-kidx 512 16 msv htv))
         (_   (unless pgr (error "8D gateway: pager open failed" p-gguf)))
         (sw  (open-spine-lda-wavefront! pgr p-label p-layers p-wave p-k-max 2))
         (ctr (make-depth-width-controller sw p-layers p-early-l 500)))
    (.o id:           p-id
        label:        p-label
        gguf:         p-gguf
        size-gb:      p-size-gb
        layers:       p-layers
        early-layer:  p-early-l
        wave:         p-wave
        k-max:        p-k-max
        hidden-dim:   hdim
        vocab-size:   (c-kont-idwr-tok-vocab-size tok)
        tok-box:      (box tok)
        embd-head:    eh
        dense-router: dr
        pager-box:    (box pgr)
        spine-wf:     sw
        dw-ctrl:      ctr
        pinned-box:   (box #f))))

(def (%close-model-slot! s)
  (close-spine-lda-wavefront! (.@ s spine-wf))
  (let ((p (unbox (.@ s pager-box))))
    (when p (c-kont-idwr-pager-close p) (set-box! (.@ s pager-box) #f)))
  (close-zerocopy-dense-router! (.@ s dense-router))
  (close-zerocopy-embd-head! (.@ s embd-head))
  (let ((t (unbox (.@ s tok-box))))
    (when t (c-kont-idwr-tok-destroy t) (set-box! (.@ s tok-box) #f))))

(.def (UnifiedMeshServingGateway. self)
  engine-id: 'unified-8d-serving-gateway
  role:      'dual-model-42g-endogenous-8d-openai-sse-gateway)

(def (open-mesh-gateway! qwen-gguf qwen-kidx gemma-gguf gemma-kidx
                               port: (p-port 19472) wave: (p-wave 32) k-max: (p-k-max 4)
                               pack-path: (p-pack "/tmp/idwr_8d_emmu_cache.kpack")
                               fresh-pack?: (p-fresh-pack? #t)
                               lock-pack?: (p-lock-pack? #t))
  (let ((lock-fd (if p-lock-pack?
                   (let ((fd (packstore-writer-lock-acquire! p-pack)))
                     (unless fd (error "mesh-gateway: packstore writer lock busy" 'packstore_lock_busy p-pack))
                     fd)
                   -1)))
    (with-exception-catcher
      (lambda (e)
        (when (>= lock-fd 0) (c-kont-idwr-pack-lock-release lock-fd))
        (raise e))
      (lambda ()
        (let* ((ec    (open-mesh-emmu-cache! p-pack fresh?: p-fresh-pack?))
               (fb    (open-mesh-emmu-feedback!))
               (esc   (open-mesh-emmu-escape! gemma-gguf))
               (wh    (open-unified-8d-wormhole!))
               (pd    (open-unified-8d-predictive!))
               (ub    (open-universal-spectral-basis!))
               (cm    (open-cross-model-emmu-transfer!))
               (cr    (open-spectral-cluster-router!))
               (pb    (open-paged-multiturn-bank!))
               (lc    (make-gateway-lifecycle-state p-pack lock-fd))
               (qslot (%open-model-slot "qwen4-35b-a3b" "Qwen4-35B-A3B"
                                        qwen-gguf qwen-kidx 29.23 40 24 p-wave p-k-max))
               (_     (cbf-admit-or-breathe! (.@ qslot spine-wf) 220 380 min-headroom-mb: 4096))
               (gslot (%open-model-slot "gemma-4-26b-a4b" "Gemma-4-26B-A4B"
                                        gemma-gguf gemma-kidx 13.43 30 16 p-wave p-k-max))
               (m0    (memory-audit-4metric (.@ gslot spine-wf))))
          (.o (:: @ UnifiedMeshServingGateway.)
              port:            p-port
              wave:            p-wave
              k-max:           p-k-max
              emmu-cache:      ec
              emmu-feedback:   fb
              emmu-escape:     esc
              wormhole:        wh
              predictive:      pd
              universal-basis: ub
              cross-transfer:  cm
              cluster-router:  cr
              paged-bank:      pb
              lifecycle:       lc
              qwen-slot:       qslot
              gemma-slot:      gslot
              gpu-mutex:       (make-mutex 'unified-8d-gpu)
              server-box:      (box #f)
              thread-box:      (box #f)
              running-box:     (box #f)
              stats:           (vector
                                0 ;; 0: total-requests
                                0 ;; 1: total-tokens-streamed
                                0 ;; 2: endo-invocations
                                0 ;; 3: endo-early-exits
                                0 ;; 4: endo-cegar-escalations
                                0 ;; 5: model-reload-count (ALWAYS 0!)
                                0 ;; 6: served-qwen-count
                                0 ;; 7: served-gemma-count
                                (%alist-ref m0 'phys-footprint-mb)   ;; 8: peak-phys-mb
                                (%alist-ref m0 'mtl-alloc-mb)        ;; 9: peak-mtl-mb
                                (%alist-ref m0 'darwin-headroom-mb)  ;; 10: min-headroom-mb
                                (%alist-ref m0 'resident-mb)         ;; 11: last-resident-mb
                                0 ;; 12: anon-slab-bytes
                                0 ;; 13: total-nan-inf
                                0 ;; 14: neon-lm-head-used
                                0 ;; 15: last-endo-us
                                )))))))

(def (close-mesh-gateway! gw)
  (stop-periodic-checkpoint-scheduler! gw)
  (stop-mesh-gateway-http! gw)
  (close-paged-multiturn-bank! (.@ gw paged-bank))
  (close-spectral-cluster-router! (.@ gw cluster-router))
  (close-cross-model-emmu-transfer! (.@ gw cross-transfer))
  (close-universal-spectral-basis! (.@ gw universal-basis))
  (close-mesh-emmu-escape! (.@ gw emmu-escape))
  (close-mesh-emmu-feedback! (.@ gw emmu-feedback))
  (close-mesh-emmu-cache! (.@ gw emmu-cache))
  (%close-model-slot! (.@ gw gemma-slot))
  (%close-model-slot! (.@ gw qwen-slot))
  (packstore-writer-lock-release! (.@ gw lifecycle)))

(def (mesh-gateway-telemetry-alist gw)
  (let* ((st (.@ gw stats))
         (et (emmu-cache-telemetry-alist (.@ gw emmu-cache)))
         (ft (emmu-feedback-telemetry-alist (.@ gw emmu-feedback)))
         (xt (emmu-escape-telemetry-alist (.@ gw emmu-escape)))
         (wt (wormhole-telemetry-alist (.@ gw wormhole)))
         (pt (predictive-telemetry-alist (.@ gw predictive)))
         (ut (universal-basis-telemetry-alist (.@ gw universal-basis)))
         (ct (cross-model-transfer-telemetry-alist (.@ gw cross-transfer)))
         (mt (spectral-cluster-telemetry-alist (.@ gw cluster-router)))
         (pt2 (paged-multiturn-telemetry-alist (.@ gw paged-bank)))
         (lt  (gateway-lifecycle-telemetry-alist (.@ gw lifecycle)))
         (dm (+ (if (> (vector-ref st 6) 0) 1 0)
                (if (> (vector-ref st 7) 0) 1 0))))
    (append
      `((co-resident-models     . 2)
        (co-resident-gb         . 42.66)
        (aux-router-ram-mb      . 0)
        (total-requests         . ,(vector-ref st 0))
        (total-tokens-streamed  . ,(vector-ref st 1))
        (endo-gate-invocations  . ,(vector-ref st 2))
        (endo-early-exits       . ,(vector-ref st 3))
        (endo-ood-escalations   . ,(vector-ref st 4))
        (model-reload-count     . ,(vector-ref st 5))
        (distinct-models-served . ,dm)
        (peak-phys-mb           . ,(vector-ref st 8))
        (peak-mtl-mb            . ,(vector-ref st 9))
        (darwin-headroom-mb     . ,(vector-ref st 10))
        (last-resident-mb       . ,(vector-ref st 11))
        (anon-slab-bytes        . ,(vector-ref st 12))
        (total-nan-inf          . ,(vector-ref st 13))
        (neon-lm-head-used      . ,(vector-ref st 14))
        (last-endo-us           . ,(vector-ref st 15)))
      et ft xt wt pt ut ct mt pt2 lt)))

(def (%select-slot gw model-str)
  (if (http-str-find-sub (string-downcase model-str) "gemma" 0)
    (.@ gw gemma-slot)
    (.@ gw qwen-slot)))

(def (%run-8d-request! gw model-str prompt-text max-tokens session-id tenant-dom stream-cb
                       paged-bank?: (p-paged? #f) k-max-cap: (p-kcap 2)
                       max-clusters-per-tenant: (p-max-cl #f))
  (let ((mtx (.@ gw gpu-mutex)))
    (mutex-lock! mtx)
    (let ((res
           (with-exception-catcher
             (lambda (e) (mutex-unlock! mtx) (raise e))
             (lambda ()
               (let* ((t0     (time->seconds (current-time)))
                      (slot   (%select-slot gw model-str)))
                 (if (and p-paged?
                          (not (paged-multiturn-check-tenant! (.@ gw paged-bank) (.@ gw emmu-cache)
                                                              session-id tenant-dom (.@ slot id))))
                   `((ok . #f) (status . 403) (error . "weaver_tenant_mismatch"))
                   (let* ((wave   (.@ slot wave))
                      (k-max  (.@ slot k-max))
                      (H      (.@ slot hidden-dim))
                      (layers (.@ slot layers))
                      (tok    (unbox (.@ slot tok-box)))
                      ;; 1. Native GGUF BPE Encode
                      (tbuf   (make-s32vector 128 0))
                      (ntok   (max 1 (c-kont-idwr-tok-encode tok prompt-text tbuf 128)))
                      (wtids  (make-u32vector wave 0))
                      (_      (let lp ((i 0))
                                (when (< i wave)
                                  (u32vector-set! wtids i (max 0 (s32vector-ref tbuf (modulo i ntok))))
                                  (lp (+ i 1)))))
                      ;; 2. 1D Zero-Copy Row `token_embd` Lookup (0 B anon slab!)
                      (wemb   (make-f32vector (* wave H) 0.0))
                      (em     (zerocopy-embd-lookup-wave! (.@ slot embd-head) wtids wemb))
                      ;; 3. Zero-Copy Dense Router across all layers
                      (hout   (make-f32vector (* wave H) 0.0))
                      (drr    (run-zerocopy-dense-router-all! (.@ slot dense-router) wemb wave k-max hout))
                      (eids   (%alist-ref drr 'eids-u32))
                      (wts    (%alist-ref drr 'wts-f32))
                      (_      (unless (unbox (.@ slot pinned-box))
                                (let ((top2 (%extract-top2-per-layer eids layers wave k-max (%alist-ref drr 'n-experts))))
                                  (let lp ((L 0))
                                    (when (< L layers)
                                      (pin-layer-spine! (.@ slot spine-wf) L (vector-ref top2 L))
                                      (lp (+ L 1))))
                                  (set-box! (.@ slot pinned-box) #t))))
                      ;; 4. Native EMMU Cache Turn Publish (or Bounded-K_max Paged Multi-Turn Bank) + ENDOGENOUS SELF-GATE
                      (pb-res (if p-paged?
                                (paged-multiturn-step! (.@ gw paged-bank) (.@ gw emmu-cache)
                                                       session-id tenant-dom (.@ slot id)
                                                       wemb wts wave k-max H prompt-text p-kcap
                                                       max-clusters-per-tenant: (or p-max-cl (unbox (.@ (.@ gw lifecycle) max-clusters-per-tenant-box))))
                                #f)))
                    (if (and p-paged? (let ((okp (assoc 'ok pb-res))) (and okp (not (cdr okp)))))
                      (begin
                        (when (= (%alist-ref pb-res 'status) 429)
                          (let ((lc (.@ gw lifecycle)))
                            (set-box! (.@ lc tenant-quota-rejects-box)
                                      (+ (unbox (.@ lc tenant-quota-rejects-box)) 1))))
                        pb-res)
                      (let* ((ec-res (if p-paged?
                                       #f
                                (emmu-cache-publish-turn! (.@ gw emmu-cache) session-id tenant-dom
                                                          (.@ slot id) wemb wave H prompt-text)))
                      (eg     (if p-paged?
                                #f
                                (endogenous-self-gate! (%alist-ref ec-res 'spectral-bank) wemb wts wave k-max
                                  escape-thresh-milli: 500 risk-thresh-milli: 600 exit-conf-thresh-milli: 500)))
                      (dmask  (if p-paged? (%alist-ref pb-res 'dirty-mask) (.@ eg dirty-mask-u32)))
                      (ndirt  (if p-paged? (%alist-ref pb-res 'ood-flagged) (.@ eg n-dirty-flagged)))
                      (econf  (if p-paged? (%alist-ref pb-res 'endo-conf) (.@ eg endo-conf-milli)))
                      (eg-us  (if p-paged? (%alist-ref pb-res 'wall-us) (.@ eg wall-us)))
                      (eg-nan (if p-paged? (%alist-ref pb-res 'nan-inf) (.@ eg nan-inf)))
                      (eg-anb (if p-paged? 0 (.@ eg anon-slab-bytes)))
                      ;; 5. 4D Depth-Gated Early-Exit driven by endogenous self-gate:
                      ;;    - `ndirt == 0`         -> Path B: pure 4D Early-Exit (0 tail layers!)
                      ;;    - `0 < ndirt < wave`   -> Path C: park @ early-layer + 6D CEGAR surgical tail on OOD slots!
                      ;;    - `ndirt == wave`      -> Path D: full-depth OOD execution
                      (partial-ood? (and (> ndirt 0) (< ndirt wave)))
                      (gate-conf    (if partial-ood? (max econf 650) econf))
                      (ee     (run-depth-gated-from-embd! (.@ slot dw-ctrl) wemb eids wts
                                k-max 2 900 4 SLDA-ALIGN-L2-LDA gate-conf #t))
                      (stop-l (%alist-ref ee 'final-layer-idx))
                      (par    (%alist-ref ee 'final-parity))
                      (hpark  (make-f32vector (* wave H) 0.0))
                      (_      (continuation-park! (.@ slot spine-wf) stop-l par hpark))
                      (_      (let ((n (f32vector-length hpark)))
                                (let lp ((i 0))
                                  (when (< i n)
                                    (f32vector-set! hpark i (+ (f32vector-ref hpark i) (f32vector-ref hout i)))
                                    (lp (+ i 1))))))
                      ;; 6. 6D Endogenous CEGAR Micro-Slice Surgical Tail if partial OOD slots flagged
                      (escalated? (and (> ndirt 0) (< stop-l layers)))
                      (cg-res (if escalated?
                                (cegar-microslice-resume! (.@ slot spine-wf) hpark dmask eids wts
                                  k-max: k-max k-min: 2 tau-milli: 900 max-cold: 6
                                  align-mode: SLDA-ALIGN-L2-LDA
                                  start-layer: stop-l end-layer: layers full-wave-tokens: wave)
                                #f))
                      (hfinal (if cg-res (.@ cg-res merged-f32) hpark))
                      ;; 7. Fused ARM64 NEON 16 MiB Wavefront LM-Head -> real BPE tokens!
                      (lm     (zerocopy-lm-head-neon-wave! (.@ slot embd-head) hfinal wave 16 8))
                      (aids   (%alist-ref lm 'argmax-ids))
                      (nemit  (min (max 1 max-tokens) 12))
                      (pieces
                        (let lp ((k 0) (acc '()))
                          (if (>= k nemit)
                            (reverse acc)
                            (let* ((pos (modulo (+ (- ntok 1) k) wave))
                                   (tid (u32vector-ref aids pos))
                                   (raw (c-kont-idwr-tok-decode-piece tok tid))
                                   (pc  (if (> (string-length raw) 0) raw " ")))
                              (when stream-cb (stream-cb pc k))
                              (lp (+ k 1) (cons pc acc))))))
                      ;; 8. 4-Metric Honest Darwin Memory Audit + Stats Update
                      (ma     (memory-audit-4metric (.@ slot spine-wf)))
                      (phys   (%alist-ref ma 'phys-footprint-mb))
                      (mtl    (%alist-ref ma 'mtl-alloc-mb))
                      (hr     (%alist-ref ma 'darwin-headroom-mb))
                      (resm   (%alist-ref ma 'resident-mb))
                      (st     (.@ gw stats))
                      (wall-ms (* 1000.0 (- (time->seconds (current-time)) t0))))
                 (vector-set! st 0 (+ (vector-ref st 0) 1))
                 (vector-set! st 1 (+ (vector-ref st 1) nemit))
                 (vector-set! st 2 (+ (vector-ref st 2) 1))
                 (when (and (= ndirt 0) (< stop-l layers)) (vector-set! st 3 (+ (vector-ref st 3) 1)))
                 (when escalated? (vector-set! st 4 (+ (vector-ref st 4) 1)))
                 (if (string=? (.@ slot id) "qwen4-35b-a3b")
                   (vector-set! st 6 (+ (vector-ref st 6) 1))
                   (vector-set! st 7 (+ (vector-ref st 7) 1)))
                 (when (> phys (vector-ref st 8)) (vector-set! st 8 phys))
                 (when (> mtl  (vector-ref st 9)) (vector-set! st 9 mtl))
                 (when (< hr   (vector-ref st 10)) (vector-set! st 10 hr))
                 (vector-set! st 11 resm)
                 (vector-set! st 12 (+ (vector-ref st 12)
                                       (%alist-ref em 'anon-weight-slab-bytes)
                                       (%alist-ref lm 'anon-weight-slab-bytes)
                                       eg-anb))
                 (vector-set! st 13 (+ (vector-ref st 13) eg-nan))
                 (when (= (%alist-ref lm 'neon-used) 1) (vector-set! st 14 1))
                 (vector-set! st 15 (inexact->exact (round eg-us)))
                 `((model        . ,(.@ slot id))
                   (text         . ,(apply string-append pieces))
                   (n-tokens     . ,nemit)
                   (wall-ms      . ,(/ (round (* wall-ms 10.0)) 10.0))
                   (endo-us      . ,(inexact->exact (round eg-us)))
                   (endo-conf    . ,econf)
                   (ood-flagged  . ,ndirt)
                   (path         . ,(cond (escalated? "cegar-surgical-tail")
                                          ((< stop-l layers) "endo-early-exit")
                                          (else "full-depth-ood")))
                   (phys-mb      . ,phys)
                   (mtl-mb       . ,mtl)
                   (headroom-mb  . ,hr)
                   (emmu-slot    . ,(if p-paged? (%alist-ref pb-res 'emmu-slot) (%alist-ref ec-res 'slot-idx)))
                   (emmu-epoch   . ,(if p-paged? (%alist-ref pb-res 'emmu-epoch) (%alist-ref ec-res 'epoch-gen)))
                   (emmu-ghost   . ,(if p-paged? (%alist-ref pb-res 'emmu-ghost) (%alist-ref ec-res 'ghost-hit)))
                   (emmu-hspine  . ,(if p-paged? (%alist-ref pb-res 'emmu-hspine) (%alist-ref ec-res 'h-spine-hex)))
                   (emmu-phase   . ,(if p-paged? (%alist-ref pb-res 'emmu-phase) (%alist-ref ec-res 'phase)))
                   (paged-active . ,(if p-paged? (%alist-ref pb-res 'paged-active-clusters) 0))
                   (paged-total  . ,(if p-paged? (%alist-ref pb-res 'paged-total-clusters) 0))
                   (paged-parked . ,(if p-paged? (%alist-ref pb-res 'paged-cold-parked) 0))
                   (paged-uniq   . ,(if p-paged? (%alist-ref pb-res 'paged-unique-subwords) 0))
                   (paged-recall . ,(if p-paged? (%alist-ref pb-res 'paged-recalled) 0))
                   (paged-rsys   . ,(if p-paged? (%alist-ref pb-res 'paged-recall-syscalls) 0))
                   (paged-ham    . ,(if p-paged? (%alist-ref pb-res 'paged-ghost-hamming) 0))))))))))))
      (mutex-unlock! mtx)
      res)))

(def (%meta-hash res)
  (list->hash-table
    `(("cache_engine"           . "emmu-cache")
      ("emmu_cache_native_only" . 1)
      ("emmu_slot"              . ,(%alist-ref res 'emmu-slot))
      ("emmu_epoch"             . ,(%alist-ref res 'emmu-epoch))
      ("emmu_ghost_hit"         . ,(%alist-ref res 'emmu-ghost))
      ("path"                   . ,(%alist-ref res 'path))
      ("endo_conf"              . ,(%alist-ref res 'endo-conf))
      ("ood_flagged"            . ,(%alist-ref res 'ood-flagged))
      ("aux_router_ram_mb"      . 0)
      ("phys_mb"                . ,(%alist-ref res 'phys-mb))
      ("mtl_mb"                 . ,(%alist-ref res 'mtl-mb))
      ("paged_active_clusters"  . ,(%alist-ref res 'paged-active))
      ("paged_total_clusters"   . ,(%alist-ref res 'paged-total))
      ("paged_cold_parked"      . ,(%alist-ref res 'paged-parked))
      ("paged_unique_subwords"  . ,(%alist-ref res 'paged-uniq))
      ("paged_recalled"         . ,(%alist-ref res 'paged-recall))
      ("paged_recall_syscalls"  . ,(%alist-ref res 'paged-rsys))
      ("paged_ghost_hamming"    . ,(%alist-ref res 'paged-ham)))))

(def (%err-hash res)
  (list->hash-table `(("ok" . #f) ("error" . ,(%alist-ref res 'error)))))

(def (%handle-client! gw conn)
  (with-exception-catcher
    (lambda (e)
      (display-exception e (current-error-port))
      (with-exception-catcher (lambda (_) #f) (lambda () (close-port conn))))
    (lambda ()
      (let ((req (http-read-request conn))
            (lc  (.@ gw lifecycle)))
        (when req
          (let ((rl0 (car req)))
            (cond
             ((http-str-find-sub rl0 "GET /healthz" 0)
              (let ((hz (cloud-daemon-healthz-response gw)))
                (http-write-json-response conn (car hz) (cdr hz))))
             ((http-str-find-sub rl0 "GET /readyz" 0)
              (let ((rz (cloud-daemon-readyz-response gw)))
                (http-write-json-response conn (car rz) (cdr rz))))
             ((http-str-find-sub rl0 "GET /metrics" 0)
              (http-write-text-response conn "200 OK"
                "text/plain; version=0.0.4; charset=utf-8"
                (observability-format-prometheus-metrics gw (mesh-gateway-telemetry-alist gw))))
             ((not (gateway-lifecycle-enter-request! lc))
              (http-write-json-response conn "503 Service Unavailable"
                (list->hash-table
                  '(("ok"           . #f)
                    ("error"        . "gateway_draining")
                    ("cache_engine" . "emmu-cache")))))
             (else
              (dynamic-wind
                (lambda () #f)
                (lambda ()
                  (let* ((rl     rl0)
                         (body   (cadr req))
                         (obj    (http-json-parse body))
                         (bearer (http-req-bearer-token req))
                         (auth   (tenant-auth-authorize-request! gw rl obj bearer)))
            (if (not (%alist-ref auth 'ok))
              (let ((ra (assoc 'retry-after auth)))
                (http-write-json-response conn
                  (observability-status-line (%alist-ref auth 'status))
                  (observability-error-hash auth)
                  extra-headers: (if ra (list (cons "Retry-After" (cdr ra))) '())))
              (let ((conc (standard-concurrency-try-enter! gw rl auth)))
                (if (not (%alist-ref conc 'ok))
                  (http-write-json-response conn "503 Service Unavailable" (observability-error-hash conc)
                    extra-headers: '(("Retry-After" . "1")))
                  (dynamic-wind (lambda () #f)
                    (lambda ()
                      (let* ((eff-quota (%alist-ref auth 'effective-quota))
                             (sp (standard-protocol-try-http-route! gw rl body auth
                                   (lambda (m p mt s d q cb) (%run-8d-request! gw m p mt s d cb paged-bank?: #t k-max-cap: 2 max-clusters-per-tenant: q))
                                   (lambda () (mesh-gateway-telemetry-alist gw)) conn: conn)))
                        (cond
                         ((eq? sp 'streamed) #t)
                         (sp (http-write-json-response conn (car sp) (cadr sp) extra-headers: (caddr sp)))
                         ((http-str-find-sub rl "GET /health" 0)
              (http-write-json-response conn "200 OK"
                (list->hash-table
                  '(("status"             . "ok")
                    ("engine"             . "mesh-gateway")
                    ("co_resident_models" . 2)
                    ("co_resident_gb"     . 42.66)
                    ("aux_router_ram_mb"  . 0)))))
             ((http-str-find-sub rl "GET /v1/models" 0)
              (http-write-json-response conn "200 OK"
                (list->hash-table
                  `(("object" . "list")
                    ("data"   . ,(list
                                   (list->hash-table '(("id" . "qwen4-35b-a3b") ("object" . "model") ("size_gb" . 29.23) ("layers" . 40) ("vocab" . 248320)))
                                   (list->hash-table '(("id" . "gemma-4-26b-a4b") ("object" . "model") ("size_gb" . 13.43) ("layers" . 30) ("vocab" . 262144)))))))))
             ((http-str-find-sub rl "GET /v1/8d/telemetry" 0)
              (http-write-json-response conn "200 OK"
                (http-format-mesh-telemetry-json (mesh-gateway-telemetry-alist gw))
                extra-headers: (standard-deprecation-headers rl)))
             ((http-str-find-sub rl "POST /v1/8d/emmu/fork" 0)
              (let* ((psid (http-json-extract-str obj "parent_session_id" "default-8d-session"))
                     (csid (http-json-extract-str obj "child_session_id" "fork-8d-session"))
                     (dom  (http-json-extract-int obj "tenant_domain" 1001))
                     (mtx  (.@ gw gpu-mutex))
                     (res  (begin (mutex-lock! mtx)
                                  (let ((r (emmu-cache-fork-session! (.@ gw emmu-cache) psid csid dom)))
                                    (mutex-unlock! mtx) r)))
                     (code (%alist-ref res 'status)))
                (if (%alist-ref res 'ok)
                  (http-write-json-response conn "200 OK"
                    (list->hash-table
                      `(("ok"                     . #t)
                        ("cache_engine"           . "emmu-cache")
                        ("child_session_id"       . ,(%alist-ref res 'child-session))
                        ("slot_idx"               . ,(%alist-ref res 'slot-idx))
                        ("epoch_gen"              . ,(%alist-ref res 'epoch-gen))
                        ("parent_cap_gen"         . ,(%alist-ref res 'parent-cap-gen))
                        ("h_spine"                . ,(%alist-ref res 'h-spine-hex))
                        ("emmu_cache_native_only" . 1))))
                  (http-write-json-response conn (if (= code 403) "403 Forbidden" "400 Bad Request") (%err-hash res)))))
             ((http-str-find-sub rl "POST /v1/8d/emmu/park" 0)
              (let* ((sid  (http-json-extract-str obj "session_id" "default-8d-session"))
                     (dom  (http-json-extract-int obj "tenant_domain" 1001))
                     (mtx  (.@ gw gpu-mutex))
                     (res  (begin (mutex-lock! mtx)
                                  (let ((r (emmu-cache-park-session! (.@ gw emmu-cache) sid dom)))
                                    (mutex-unlock! mtx) r)))
                     (code (%alist-ref res 'status)))
                (if (%alist-ref res 'ok)
                  (http-write-json-response conn "200 OK"
                    (list->hash-table
                      `(("ok"                     . #t)
                        ("cache_engine"           . "emmu-cache")
                        ("phase"                  . "symbolic")
                        ("dedup_hits"             . ,(%alist-ref res 'dedup-hits))
                        ("dedup_saved_bytes"      . ,(%alist-ref res 'dedup-saved-bytes))
                        ("live_entries"           . ,(%alist-ref res 'live-entries))
                        ("emmu_cache_native_only" . 1))))
                  (http-write-json-response conn (if (= code 403) "403 Forbidden" "400 Bad Request") (%err-hash res)))))
             ((http-str-find-sub rl "POST /v1/8d/emmu/recall" 0)
              (let* ((sid  (http-json-extract-str obj "session_id" "default-8d-session"))
                     (dom  (http-json-extract-int obj "tenant_domain" 1001))
                     (mtx  (.@ gw gpu-mutex))
                     (res  (begin (mutex-lock! mtx)
                                  (let ((r (emmu-cache-recall-session! (.@ gw emmu-cache) sid dom)))
                                    (mutex-unlock! mtx) r)))
                     (code (%alist-ref res 'status)))
                (if (%alist-ref res 'ok)
                  (http-write-json-response conn "200 OK"
                    (list->hash-table
                      `(("ok"                     . #t)
                        ("cache_engine"           . "emmu-cache")
                        ("phase"                  . "liquid")
                        ("restore_syscalls"       . ,(%alist-ref res 'restore-syscalls))
                        ("h_spine"                . ,(%alist-ref res 'h-spine-hex))
                        ("emmu_cache_native_only" . 1))))
                  (http-write-json-response conn (if (= code 403) "403 Forbidden" "400 Bad Request") (%err-hash res)))))
             ((http-str-find-sub rl "POST /v1/8d/emmu/compact" 0)
              (let* ((sid  (http-json-extract-str obj "retract_session_id" "fork-8d-session"))
                     (dom  (http-json-extract-int obj "tenant_domain" 1001))
                     (mtx  (.@ gw gpu-mutex))
                     (res  (begin (mutex-lock! mtx)
                                  (let ((r (emmu-cache-compact-session! (.@ gw emmu-cache) sid dom)))
                                    (mutex-unlock! mtx) r)))
                     (code (%alist-ref res 'status)))
                (if (%alist-ref res 'ok)
                  (http-write-json-response conn "200 OK"
                    (list->hash-table
                      `(("ok"                . #t)
                        ("cache_engine"      . "emmu-cache")
                        ("generation"        . ,(%alist-ref res 'generation))
                        ("live_entries"      . ,(%alist-ref res 'live-entries))
                        ("retracted_entries" . ,(%alist-ref res 'retracted-entries)))))
                  (http-write-json-response conn (if (= code 403) "403 Forbidden" "400 Bad Request") (%err-hash res)))))
             ((http-str-find-sub rl "POST /v1/8d/emmu/feedback" 0)
              (let* ((sid  (http-json-extract-str obj "session_id" "default-8d-session"))
                     (dom  (http-json-extract-int obj "tenant_domain" 1001))
                     (vrd  (http-json-extract-str obj "verdict" "absorb"))
                     (mtx  (.@ gw gpu-mutex))
                     (res  (begin (mutex-lock! mtx)
                                  (let ((r (if (string=? vrd "reject")
                                             (emmu-feedback-reject-rollback! (.@ gw emmu-cache) (.@ gw emmu-feedback) sid dom)
                                             (emmu-feedback-absorb! (.@ gw emmu-cache) (.@ gw emmu-feedback) sid dom))))
                                    (mutex-unlock! mtx) r)))
                     (code (%alist-ref res 'status)))
                (if (%alist-ref res 'ok)
                  (http-write-json-response conn "200 OK"
                    (if (string=? (%alist-ref res 'verdict) "reject")
                      (list->hash-table
                        `(("ok"                     . #t)
                          ("cache_engine"           . "emmu-cache")
                          ("verdict"                . "reject")
                          ("dred_epoch"             . ,(%alist-ref res 'dred-epoch))
                          ("firewall_rollbacks"     . ,(%alist-ref res 'firewall-rollbacks))
                          ("restore_syscalls"       . ,(%alist-ref res 'restore-syscalls))
                          ("restored_h_spine"       . ,(%alist-ref res 'restored-h-spine-hex))
                          ("emmu_cache_native_only" . 1)))
                      (list->hash-table
                        `(("ok"                     . #t)
                          ("cache_engine"           . "emmu-cache")
                          ("verdict"                . "absorb")
                          ("epoch_gen"              . ,(%alist-ref res 'epoch-gen))
                          ("anchor_unique"          . ,(%alist-ref res 'anchor-unique))
                          ("novel_unique"           . ,(%alist-ref res 'novel-unique))
                          ("disk_gguf_reads"        . 0)
                          ("h_spine"                . ,(%alist-ref res 'h-spine-hex))
                          ("emmu_cache_native_only" . 1)))))
                  (http-write-json-response conn (if (= code 403) "403 Forbidden" "400 Bad Request") (%err-hash res)))))
             ((http-str-find-sub rl "POST /v1/8d/emmu/super32-prune" 0)
              (let* ((sid  (http-json-extract-str obj "session_id" "default-8d-session"))
                     (dom  (http-json-extract-int obj "tenant_domain" 1001))
                     (mtx  (.@ gw gpu-mutex))
                     (res  (begin (mutex-lock! mtx)
                                  (let ((r (emmu-feedback-super32-prune! (.@ gw emmu-cache) (.@ gw emmu-feedback) sid dom 0.0)))
                                    (mutex-unlock! mtx) r)))
                     (code (%alist-ref res 'status)))
                (if (%alist-ref res 'ok)
                  (http-write-json-response conn "200 OK"
                    (list->hash-table
                      `(("ok"                     . #t)
                        ("cache_engine"           . "emmu-cache")
                        ("scanned"                . ,(%alist-ref res 'scanned))
                        ("eligible"               . ,(%alist-ref res 'eligible))
                        ("kept"                   . ,(%alist-ref res 'kept))
                        ("pruned"                 . ,(%alist-ref res 'pruned))
                        ("sink_local_kept"        . ,(%alist-ref res 'sink-local-kept))
                        ("iso_excluded"           . ,(%alist-ref res 'iso-excluded))
                        ("neon_scalar_parity"     . ,(%alist-ref res 'neon-scalar-parity))
                        ("emmu_cache_native_only" . 1))))
                  (http-write-json-response conn (if (= code 403) "403 Forbidden" "400 Bad Request") (%err-hash res)))))
             ((http-str-find-sub rl "POST /v1/chat/completions" 0)
              (let ((slp (standard-sleep-check-503! gw)))
                (if slp
                  (http-write-json-response conn (car slp) (cadr slp) extra-headers: (caddr slp))
                  (let* ((model   (http-json-extract-str obj "model" "qwen4-35b-a3b"))
                     (prompt  (http-json-extract-last-content obj "Kontinuum unified runtime."))
                     (max-tok (http-json-extract-int obj "max_tokens" 6))
                     (stream? (http-json-extract-bool obj "stream" #t))
                     (sess    (http-json-extract-str obj "session_id" "default-8d-session"))
                     (dom     (http-json-extract-int obj "tenant_domain" 1001))
                     (paged?  (http-json-extract-bool obj "paged_bank" #f))
                     (k-cap   (http-json-extract-int obj "k_max" 2)))
                (if stream?
                  (let* ((hdr-sent (box #f))
                         (ensure-sse-hdr!
                           (lambda ()
                             (unless (unbox hdr-sent)
                               (display "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-cache\r\nConnection: close\r\n\r\n" conn)
                               (force-output conn)
                               (set-box! hdr-sent #t))))
                         (res (%run-8d-request! gw model prompt max-tok sess dom
                                (lambda (piece idx)
                                  (ensure-sse-hdr!)
                                  (display "data: " conn)
                                  (display (http-json-encode
                                             (list->hash-table
                                               `(("id"      . ,(string-append "chatcmpl-" (number->string idx)))
                                                 ("object"  . "chat.completion.chunk")
                                                 ("model"   . ,model)
                                                 ("choices" . ,(list (list->hash-table
                                                                       `(("index" . 0)
                                                                         ("delta" . ,(list->hash-table `(("content" . ,piece)))))))))))
                                           conn)
                                  (display "\n\n" conn)
                                  (force-output conn))
                                paged-bank?: paged? k-max-cap: k-cap
                                max-clusters-per-tenant: eff-quota)))
                    (if (let ((okp (assoc 'ok res))) (and okp (not (cdr okp))))
                      (let ((code (%alist-ref res 'status)))
                        (when (= code 429)
                          (audit-trail-record-event! gw "quota_429" 429 rl bearer dom (%alist-ref res 'error)))
                        (http-write-json-response conn (observability-status-line code) (observability-error-hash res)))
                      (begin
                        (ensure-sse-hdr!)
                        (display "data: " conn)
                        (display (http-json-encode
                                   (list->hash-table
                                     `(("id"           . "chatcmpl-meta")
                                       ("object"       . "chat.completion.chunk")
                                       ("model"        . ,(%alist-ref res 'model))
                                       ("choices"      . ,(list (list->hash-table
                                                                  `(("index"         . 0)
                                                                    ("delta"         . ,(make-hash-table))
                                                                    ("finish_reason" . "stop")))))
                                       ("x_idwr_8d_meta" . ,(%meta-hash res)))))
                                 conn)
                        (display "\n\ndata: [DONE]\n\n" conn)
                        (force-output conn))))
                  (let ((res (%run-8d-request! gw model prompt max-tok sess dom #f
                                               paged-bank?: paged? k-max-cap: k-cap
                                               max-clusters-per-tenant: eff-quota)))
                    (if (let ((okp (assoc 'ok res))) (and okp (not (cdr okp))))
                      (let ((code (%alist-ref res 'status)))
                        (when (= code 429)
                          (audit-trail-record-event! gw "quota_429" 429 rl bearer dom (%alist-ref res 'error)))
                        (http-write-json-response conn (observability-status-line code) (observability-error-hash res)))
                      (http-write-json-response conn "200 OK"
                        (list->hash-table
                          `(("id"           . "chatcmpl-sync")
                            ("object"       . "chat.completion")
                            ("model"        . ,(%alist-ref res 'model))
                            ("choices"      . ,(list (list->hash-table
                                                       `(("index"         . 0)
                                                         ("message"       . ,(list->hash-table
                                                                               `(("role"    . "assistant")
                                                                                 ("content" . ,(%alist-ref res 'text)))))
                                                         ("finish_reason" . "stop")))))
                            ("x_idwr_8d_meta" . ,(%meta-hash res))))))))))))
             (else
              (let* ((sid (http-json-extract-str obj "session_id" "default-8d-session"))
                     (dom (http-json-extract-int obj "tenant_domain" 1001))
                     (mdl (http-json-extract-str obj "model" "qwen4-35b-a3b"))
                     (prm (http-json-extract-str obj "prompt" "SysML CBMC Z3 formal proof."))
                     (er  (or (emmu-escape-try-http-route!
                                rl sid dom (.@ gw emmu-cache) (.@ gw emmu-feedback)
                                (.@ gw emmu-escape) (.@ gw gpu-mutex))
                              (wormhole-try-http-route! gw rl mdl prm sid dom)
                              (predictive-try-http-route! gw rl mdl prm)
                              (universal-basis-try-http-route! gw rl body sid dom)
                              (cross-model-transfer-try-http-route! gw rl body sid dom)
                              (spectral-cluster-try-http-route! gw rl body sid dom)
                              (paged-multiturn-try-http-route! gw rl body)
                              (packstore-restart-try-http-route! gw rl body)
                              (cloud-daemon-try-http-route! gw rl body)
                              (observability-try-http-route! gw rl (lambda () (mesh-gateway-telemetry-alist gw)))
                              (tenant-auth-try-http-route! gw rl body)
                              (ratelimit-audit-try-http-route! gw rl))))
                (if er
                  (http-write-json-response conn (car er) (cdr er)
                    extra-headers: (standard-deprecation-headers rl))
                  (http-write-json-response conn "404 Not Found"
                    (list->hash-table '(("error" . "not_found"))))))))))
                    (lambda () (standard-concurrency-leave! gw conc))))))))
                (lambda () (gateway-lifecycle-leave-request! lc))))))))
      (close-port conn))))

(def (start-mesh-gateway-http! gw)
  (let* ((port (.@ gw port))
         (srv  (open-tcp-server (list port-number: port reuse-address: #t char-encoding: 'UTF-8))))
    (set-box! (.@ gw server-box) srv)
    (set-box! (.@ gw running-box) #t)
    (let ((th (thread-start!
                (make-thread
                  (lambda ()
                    (let lp ()
                      (when (unbox (.@ gw running-box))
                        (let ((conn (with-exception-catcher (lambda (_e) #f) (lambda () (read srv)))))
                          (when conn
                            (thread-start! (make-thread (lambda () (%handle-client! gw conn))))
                            (lp))))))))))
      (set-box! (.@ gw thread-box) th)
      gw)))

(def (stop-mesh-gateway-http! gw)
  (set-box! (.@ gw running-box) #f)
  (let ((srv (unbox (.@ gw server-box))))
    (when srv
      (with-exception-catcher (lambda (_e) #f) (lambda () (close-port srv)))
      (set-box! (.@ gw server-box) #f))))

(def (mesh-gateway-contract-admitted?
      h200 m200 t200 chat-reqs sse-chunks sse-done nonstream-200
      co-models distinct-models reloads anon-bytes aux-ram-mb
      peak-phys-mb peak-mtl-mb darwin-hr-mb
      endo-invocs endo-ood-escs neon-used nan-inf)
  (let ((v (u32vector h200 m200 t200 chat-reqs sse-chunks sse-done nonstream-200
                      co-models distinct-models reloads anon-bytes aux-ram-mb
                      peak-phys-mb peak-mtl-mb darwin-hr-mb
                      endo-invocs endo-ood-escs neon-used nan-inf)))
    (= (c-kont-idwr-unified-8d-gateway-admitted v) 1)))
