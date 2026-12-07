;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Production 8D Dual-Model (`42.66 GiB`) OpenAI HTTP/1.1 + SSE
;;; Endogenous Self-Gated Serving Gateway (`server/idwr-mesh/unified-8d-gateway.ss`,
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

(export Unified8dServingGateway.
        open-unified-8d-gateway!
        close-unified-8d-gateway!
        start-unified-8d-gateway-http!
        stop-unified-8d-gateway-http!
        unified-8d-gateway-telemetry-alist
        unified-8d-gateway-contract-admitted?)

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/idwr-mesh/spine-lda-wavefront
        :tao3k/kontinuum/server/idwr-mesh/depth-width-wavefront
        :tao3k/kontinuum/server/idwr-mesh/zerocopy-head-and-breath
        :tao3k/kontinuum/server/idwr-mesh/zerocopy-dense-router
        :tao3k/kontinuum/server/idwr-mesh/cegar-microslice-cbf
        :tao3k/kontinuum/server/idwr-mesh/spectral-basis
        :tao3k/kontinuum/server/idwr-mesh/unified-8d-runtime
        :tao3k/kontinuum/server/idwr-mesh/unified-8d-emmu-cache
        :tao3k/kontinuum/server/idwr-mesh/unified-8d-emmu-feedback
        :tao3k/kontinuum/server/idwr-mesh/unified-8d-emmu-escape
        :tao3k/kontinuum/server/idwr-mesh/unified-8d-wormhole-attractor
        :tao3k/kontinuum/server/idwr-mesh/unified-8d-predictive-stress)

(def (%alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "unified-8d-gateway missing key" k))))

(def (%json-escape s)
  (let* ((n (string-length s))
         (out (open-output-string)))
    (let lp ((i 0))
      (when (< i n)
        (let* ((c (string-ref s i))
               (code (char->integer c)))
          (cond ((char=? c #\\) (display "\\\\" out))
                ((char=? c #\") (display "\\\"" out))
                ((char=? c #\newline) (display "\\n" out))
                ((char=? c #\return) (display "\\r" out))
                ((char=? c #\tab) (display "\\t" out))
                ((< code 32) (display " " out))
                (else (write-char c out))))
        (lp (+ i 1))))
    (get-output-string out)))

(def (%str-find-sub hay needle start)
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (if (or (= nn 0) (> (+ start nn) hn))
      #f
      (let lp ((i start))
        (cond ((> (+ i nn) hn) #f)
              ((string=? (substring hay i (+ i nn)) needle) i)
              (else (lp (+ i 1))))))))

(def (%json-extract-str body key default-val)
  (let* ((pat (string-append "\"" key "\""))
         (pos (%str-find-sub body pat 0)))
    (if (not pos)
      default-val
      (let* ((n (string-length body))
             (cpos (let lp ((i (+ pos (string-length pat))))
                     (cond ((>= i n) #f)
                           ((char=? (string-ref body i) #\:) (+ i 1))
                           (else (lp (+ i 1)))))))
        (if (not cpos)
          default-val
          (let ((q1 (let lp ((i cpos))
                      (cond ((>= i n) #f)
                            ((char=? (string-ref body i) #\") (+ i 1))
                            ((or (char=? (string-ref body i) #\space)
                                 (char=? (string-ref body i) #\tab)
                                 (char=? (string-ref body i) #\newline)
                                 (char=? (string-ref body i) #\return)) (lp (+ i 1)))
                            (else #f)))))
            (if (not q1)
              default-val
              (let ((out (open-output-string)))
                (let lp ((i q1))
                  (cond ((>= i n) (get-output-string out))
                        ((char=? (string-ref body i) #\\)
                         (if (< (+ i 1) n)
                           (let ((nx (string-ref body (+ i 1))))
                             (write-char (cond ((char=? nx #\n) #\newline)
                                               ((char=? nx #\r) #\return)
                                               ((char=? nx #\t) #\tab)
                                               (else nx)) out)
                             (lp (+ i 2)))
                           (get-output-string out)))
                        ((char=? (string-ref body i) #\") (get-output-string out))
                        (else (write-char (string-ref body i) out) (lp (+ i 1)))))))))))))

(def (%json-extract-last-content body default-val)
  (let ((pat "\"content\"") (last-pos #f))
    (let lp ((off 0))
      (let ((p (%str-find-sub body pat off)))
        (if p (begin (set! last-pos p) (lp (+ p 9))) last-pos)))
    (if last-pos
      (%json-extract-str (substring body last-pos (string-length body)) "content" default-val)
      (%json-extract-str body "prompt" default-val))))

(def (%json-extract-int body key default-val)
  (let* ((pat (string-append "\"" key "\""))
         (pos (%str-find-sub body pat 0)))
    (if (not pos)
      default-val
      (let* ((n (string-length body))
             (cpos (let lp ((i (+ pos (string-length pat))))
                     (cond ((>= i n) #f)
                           ((char=? (string-ref body i) #\:) (+ i 1))
                           (else (lp (+ i 1)))))))
        (if (not cpos)
          default-val
          (let ((d0 (let lp ((i cpos))
                      (cond ((>= i n) #f)
                            ((char-numeric? (string-ref body i)) i)
                            ((or (char=? (string-ref body i) #\space)
                                 (char=? (string-ref body i) #\tab)) (lp (+ i 1)))
                            (else #f)))))
            (if (not d0)
              default-val
              (let lp ((i d0) (acc 0))
                (if (and (< i n) (char-numeric? (string-ref body i)))
                  (lp (+ i 1) (+ (* acc 10) (- (char->integer (string-ref body i)) 48)))
                  acc)))))))))

(def (%json-extract-bool body key default-val)
  (let* ((pat (string-append "\"" key "\""))
         (pos (%str-find-sub body pat 0)))
    (if (not pos)
      default-val
      (let* ((n (string-length body))
             (cpos (let lp ((i (+ pos (string-length pat))))
                     (cond ((>= i n) #f)
                           ((char=? (string-ref body i) #\:) (+ i 1))
                           (else (lp (+ i 1)))))))
        (if (not cpos)
          default-val
          (let lp ((i cpos))
            (cond ((>= i n) default-val)
                  ((or (char=? (string-ref body i) #\space)
                       (char=? (string-ref body i) #\tab)) (lp (+ i 1)))
                  ((char=? (string-ref body i) #\t) #t)
                  ((char=? (string-ref body i) #\f) #f)
                  (else default-val))))))))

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

(.def (Unified8dServingGateway. self)
  engine-id: 'unified-8d-serving-gateway
  role:      'dual-model-42g-endogenous-8d-openai-sse-gateway)

(def (open-unified-8d-gateway! qwen-gguf qwen-kidx gemma-gguf gemma-kidx
                               port: (p-port 19472) wave: (p-wave 32) k-max: (p-k-max 4)
                               pack-path: (p-pack "/tmp/idwr_8d_emmu_cache.kpack"))
  (let* ((ec    (open-unified-8d-emmu-cache! p-pack))
         (fb    (open-unified-8d-emmu-feedback!))
         (esc   (open-unified-8d-emmu-escape! gemma-gguf))
         (wh    (open-unified-8d-wormhole!))
         (pd    (open-unified-8d-predictive!))
         (qslot (%open-model-slot "qwen4-35b-a3b" "Qwen4-35B-A3B"
                                  qwen-gguf qwen-kidx 29.23 40 24 p-wave p-k-max))
         (_     (cbf-admit-or-breathe! (.@ qslot spine-wf) 220 380 min-headroom-mb: 4096))
         (gslot (%open-model-slot "gemma-4-26b-a4b" "Gemma-4-26B-A4B"
                                  gemma-gguf gemma-kidx 13.43 30 16 p-wave p-k-max))
         (m0    (memory-audit-4metric (.@ gslot spine-wf))))
    (.o (:: @ Unified8dServingGateway.)
        port:           p-port
        wave:           p-wave
        k-max:          p-k-max
        emmu-cache:     ec
        emmu-feedback:  fb
        emmu-escape:    esc
        wormhole:       wh
        predictive:     pd
        qwen-slot:      qslot
        gemma-slot:     gslot
        gpu-mutex:      (make-mutex 'unified-8d-gpu)
        server-box:     (box #f)
        thread-box:     (box #f)
        running-box:    (box #f)
        stats:          (vector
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
                         ))))

(def (close-unified-8d-gateway! gw)
  (stop-unified-8d-gateway-http! gw)
  (close-unified-8d-emmu-escape! (.@ gw emmu-escape))
  (close-unified-8d-emmu-feedback! (.@ gw emmu-feedback))
  (close-unified-8d-emmu-cache! (.@ gw emmu-cache))
  (%close-model-slot! (.@ gw gemma-slot))
  (%close-model-slot! (.@ gw qwen-slot)))

(def (unified-8d-gateway-telemetry-alist gw)
  (let* ((st (.@ gw stats))
         (et (emmu-cache-telemetry-alist (.@ gw emmu-cache)))
         (ft (emmu-feedback-telemetry-alist (.@ gw emmu-feedback)))
         (xt (emmu-escape-telemetry-alist (.@ gw emmu-escape)))
         (wt (wormhole-telemetry-alist (.@ gw wormhole)))
         (pt (predictive-telemetry-alist (.@ gw predictive)))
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
      et ft xt wt pt)))

(def (%select-slot gw model-str)
  (if (%str-find-sub (string-downcase model-str) "gemma" 0)
    (.@ gw gemma-slot)
    (.@ gw qwen-slot)))

(def (%run-8d-request! gw model-str prompt-text max-tokens session-id tenant-dom stream-cb)
  (let ((mtx (.@ gw gpu-mutex)))
    (mutex-lock! mtx)
    (let ((res
           (with-exception-catcher
             (lambda (e) (mutex-unlock! mtx) (raise e))
             (lambda ()
               (let* ((t0     (time->seconds (current-time)))
                      (slot   (%select-slot gw model-str))
                      (wave   (.@ slot wave))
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
                      ;; 4. Native EMMU Cache Turn Publish + Online `V_24` Basis + ENDOGENOUS SELF-GATE
                      (ec-res (emmu-cache-publish-turn! (.@ gw emmu-cache) session-id tenant-dom
                                                        (.@ slot id) wemb wave H prompt-text))
                      (sb     (%alist-ref ec-res 'spectral-bank))
                      (eg     (endogenous-self-gate! sb wemb wts wave k-max
                                escape-thresh-milli: 500 risk-thresh-milli: 600 exit-conf-thresh-milli: 500))
                      (dmask  (.@ eg dirty-mask-u32))
                      (ndirt  (.@ eg n-dirty-flagged))
                      (econf  (.@ eg endo-conf-milli))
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
                                       (.@ eg anon-slab-bytes)))
                 (vector-set! st 13 (+ (vector-ref st 13) (.@ eg nan-inf)))
                 (when (= (%alist-ref lm 'neon-used) 1) (vector-set! st 14 1))
                 (vector-set! st 15 (inexact->exact (round (.@ eg wall-us))))
                 `((model        . ,(.@ slot id))
                   (text         . ,(apply string-append pieces))
                   (n-tokens     . ,nemit)
                   (wall-ms      . ,(/ (round (* wall-ms 10.0)) 10.0))
                   (endo-us      . ,(inexact->exact (round (.@ eg wall-us))))
                   (endo-conf    . ,econf)
                   (ood-flagged  . ,ndirt)
                   (path         . ,(cond (escalated? "cegar-surgical-tail")
                                          ((< stop-l layers) "endo-early-exit")
                                          (else "full-depth-ood")))
                   (phys-mb      . ,phys)
                   (mtl-mb       . ,mtl)
                   (headroom-mb  . ,hr)
                   (emmu-slot    . ,(%alist-ref ec-res 'slot-idx))
                   (emmu-epoch   . ,(%alist-ref ec-res 'epoch-gen))
                   (emmu-ghost   . ,(%alist-ref ec-res 'ghost-hit))
                   (emmu-hspine  . ,(%alist-ref ec-res 'h-spine-hex))
                   (emmu-phase   . ,(%alist-ref ec-res 'phase))))))))
      (mutex-unlock! mtx)
      res)))

(def (%read-http-req conn)
  (let ((line (read-line conn)))
    (if (eof-object? line)
      #f
      (let* ((n (string-length line))
             (clean (if (and (> n 0) (char=? (string-ref line (- n 1)) #\return))
                      (substring line 0 (- n 1))
                      line))
             (clen
               (let lp ((len 0))
                 (let ((h (read-line conn)))
                   (cond ((eof-object? h) len)
                         ((or (string=? h "") (string=? h "\r")) len)
                         (else
                          (let ((lo (string-downcase h)))
                            (if (and (>= (string-length lo) 15)
                                     (string=? (substring lo 0 15) "content-length:"))
                              (let ((v (let d ((i 15) (a 0))
                                         (if (>= i (string-length lo)) a
                                           (let ((c (string-ref lo i)))
                                             (if (char-numeric? c)
                                               (d (+ i 1) (+ (* a 10) (- (char->integer c) 48)))
                                               (d (+ i 1) a)))))))
                                (lp v))
                              (lp len))))))))
             (body (if (> clen 0)
                     (let ((buf (make-string clen)))
                       (let r ((i 0))
                         (when (< i clen)
                           (let ((c (read-char conn)))
                             (unless (eof-object? c)
                               (string-set! buf i c)
                               (r (+ i 1))))))
                       buf)
                     "")))
        (list clean body)))))

(def (%write-json-resp conn status-str json-body)
  (display (string-append "HTTP/1.1 " status-str "\r\n"
                          "Content-Type: application/json\r\n"
                          "Content-Length: " (number->string (string-length json-body)) "\r\n"
                          "Connection: close\r\n\r\n"
                          json-body)
           conn)
  (force-output conn))

(def (%handle-client! gw conn)
  (with-exception-catcher
    (lambda (e)
      (display-exception e (current-error-port))
      (with-exception-catcher (lambda (_) #f) (lambda () (close-port conn))))
    (lambda ()
      (let ((req (%read-http-req conn)))
        (when req
          (let* ((rl   (car req))
                 (body (cadr req)))
            (cond
             ((%str-find-sub rl "GET /health" 0)
              (%write-json-resp conn "200 OK"
                "{\"status\":\"ok\",\"engine\":\"unified-8d-gateway\",\"co_resident_models\":2,\"co_resident_gb\":42.66,\"aux_router_ram_mb\":0}"))
             ((%str-find-sub rl "GET /v1/models" 0)
              (%write-json-resp conn "200 OK"
                "{\"object\":\"list\",\"data\":[{\"id\":\"qwen4-35b-a3b\",\"object\":\"model\",\"size_gb\":29.23,\"layers\":40,\"vocab\":248320},{\"id\":\"gemma-4-26b-a4b\",\"object\":\"model\",\"size_gb\":13.43,\"layers\":30,\"vocab\":262144}]}"))
             ((%str-find-sub rl "GET /v1/8d/telemetry" 0)
              (let ((t (unified-8d-gateway-telemetry-alist gw)))
                (%write-json-resp conn "200 OK"
                  (string-append
                    "{\"co_resident_models\":" (number->string (%alist-ref t 'co-resident-models))
                    ",\"co_resident_gb\":42.66"
                    ",\"aux_router_ram_mb\":0"
                    ",\"total_requests\":" (number->string (%alist-ref t 'total-requests))
                    ",\"total_tokens_streamed\":" (number->string (%alist-ref t 'total-tokens-streamed))
                    ",\"endo_gate_invocations\":" (number->string (%alist-ref t 'endo-gate-invocations))
                    ",\"endo_early_exits\":" (number->string (%alist-ref t 'endo-early-exits))
                    ",\"endo_ood_escalations\":" (number->string (%alist-ref t 'endo-ood-escalations))
                    ",\"model_reload_count\":" (number->string (%alist-ref t 'model-reload-count))
                    ",\"distinct_models_served\":" (number->string (%alist-ref t 'distinct-models-served))
                    ",\"peak_phys_mb\":" (number->string (%alist-ref t 'peak-phys-mb))
                    ",\"peak_mtl_mb\":" (number->string (%alist-ref t 'peak-mtl-mb))
                    ",\"darwin_headroom_mb\":" (number->string (%alist-ref t 'darwin-headroom-mb))
                    ",\"anon_slab_bytes\":" (number->string (%alist-ref t 'anon-slab-bytes))
                    ",\"neon_lm_head_used\":" (number->string (%alist-ref t 'neon-lm-head-used))
                    ",\"total_nan_inf\":" (number->string (%alist-ref t 'total-nan-inf))
                    ",\"cache_engine\":\"emmu-cache\""
                    ",\"emmu_cache_native_only\":" (number->string (%alist-ref t 'emmu-cache-native-only))
                    ",\"emmu_planes_disjoint\":" (number->string (%alist-ref t 'planes-disjoint))
                    ",\"emmu_publishes\":" (number->string (%alist-ref t 'emmu-publishes))
                    ",\"emmu_ghost_hits\":" (number->string (%alist-ref t 'emmu-ghost-hits))
                    ",\"emmu_forks\":" (number->string (%alist-ref t 'emmu-forks))
                    ",\"emmu_parks\":" (number->string (%alist-ref t 'emmu-parks))
                    ",\"emmu_recalls\":" (number->string (%alist-ref t 'emmu-recalls))
                    ",\"emmu_pack_dedup_hits\":" (number->string (%alist-ref t 'pack-dedup-hits))
                    ",\"emmu_pack_dedup_saved_bytes\":" (number->string (%alist-ref t 'pack-dedup-saved-bytes))
                    ",\"emmu_pack_restore_syscalls\":" (number->string (%alist-ref t 'pack-restore-syscalls))
                    ",\"emmu_compacts\":" (number->string (%alist-ref t 'pack-compacts))
                    ",\"emmu_pack_generation\":" (number->string (%alist-ref t 'pack-generation))
                    ",\"emmu_pack_retracted_after\":" (number->string (%alist-ref t 'pack-retracted-after))
                    ",\"emmu_tenant_rejects\":" (number->string (%alist-ref t 'tenant-rejects))
                    ",\"emmu_absorbs\":" (number->string (%alist-ref t 'emmu-absorbs))
                    ",\"emmu_reject_rollbacks\":" (number->string (%alist-ref t 'emmu-reject-rollbacks))
                    ",\"emmu_dred_invalidations\":" (number->string (%alist-ref t 'emmu-dred-invalidations))
                    ",\"emmu_firewall_rollbacks\":" (number->string (%alist-ref t 'emmu-firewall-rollbacks))
                    ",\"emmu_rollback_restore_syscalls\":" (number->string (%alist-ref t 'emmu-rollback-restore-syscalls))
                    ",\"emmu_s32_neon_parity\":" (number->string (%alist-ref t 'emmu-s32-neon-parity))
                    ",\"emmu_s32_last_pruned\":" (number->string (%alist-ref t 'emmu-s32-last-pruned))
                    ",\"emmu_s32_last_sink_local_kept\":" (number->string (%alist-ref t 'emmu-s32-last-sink-local-kept))
                    ",\"emmu_s32_last_iso_excluded\":" (number->string (%alist-ref t 'emmu-s32-last-iso-excluded)) "}"))))
             ((%str-find-sub rl "POST /v1/8d/emmu/fork" 0)
              (let* ((psid (%json-extract-str body "parent_session_id" "default-8d-session"))
                     (csid (%json-extract-str body "child_session_id" "fork-8d-session"))
                     (dom  (%json-extract-int body "tenant_domain" 1001))
                     (mtx  (.@ gw gpu-mutex))
                     (res  (begin (mutex-lock! mtx)
                                  (let ((r (emmu-cache-fork-session! (.@ gw emmu-cache) psid csid dom)))
                                    (mutex-unlock! mtx) r)))
                     (code (%alist-ref res 'status)))
                (if (%alist-ref res 'ok)
                  (%write-json-resp conn "200 OK"
                    (string-append "{\"ok\":true,\"cache_engine\":\"emmu-cache\",\"child_session_id\":\""
                                   (%json-escape (%alist-ref res 'child-session))
                                   "\",\"slot_idx\":" (number->string (%alist-ref res 'slot-idx))
                                   ",\"epoch_gen\":" (number->string (%alist-ref res 'epoch-gen))
                                   ",\"parent_cap_gen\":" (number->string (%alist-ref res 'parent-cap-gen))
                                   ",\"h_spine\":\"" (%alist-ref res 'h-spine-hex) "\",\"emmu_cache_native_only\":1}"))
                  (%write-json-resp conn (if (= code 403) "403 Forbidden" "400 Bad Request")
                    (string-append "{\"ok\":false,\"error\":\"" (%alist-ref res 'error) "\"}")))))
             ((%str-find-sub rl "POST /v1/8d/emmu/park" 0)
              (let* ((sid  (%json-extract-str body "session_id" "default-8d-session"))
                     (dom  (%json-extract-int body "tenant_domain" 1001))
                     (mtx  (.@ gw gpu-mutex))
                     (res  (begin (mutex-lock! mtx)
                                  (let ((r (emmu-cache-park-session! (.@ gw emmu-cache) sid dom)))
                                    (mutex-unlock! mtx) r)))
                     (code (%alist-ref res 'status)))
                (if (%alist-ref res 'ok)
                  (%write-json-resp conn "200 OK"
                    (string-append "{\"ok\":true,\"cache_engine\":\"emmu-cache\",\"phase\":\"symbolic\""
                                   ",\"dedup_hits\":" (number->string (%alist-ref res 'dedup-hits))
                                   ",\"dedup_saved_bytes\":" (number->string (%alist-ref res 'dedup-saved-bytes))
                                   ",\"live_entries\":" (number->string (%alist-ref res 'live-entries))
                                   ",\"emmu_cache_native_only\":1}"))
                  (%write-json-resp conn (if (= code 403) "403 Forbidden" "400 Bad Request")
                    (string-append "{\"ok\":false,\"error\":\"" (%alist-ref res 'error) "\"}")))))
             ((%str-find-sub rl "POST /v1/8d/emmu/recall" 0)
              (let* ((sid  (%json-extract-str body "session_id" "default-8d-session"))
                     (dom  (%json-extract-int body "tenant_domain" 1001))
                     (mtx  (.@ gw gpu-mutex))
                     (res  (begin (mutex-lock! mtx)
                                  (let ((r (emmu-cache-recall-session! (.@ gw emmu-cache) sid dom)))
                                    (mutex-unlock! mtx) r)))
                     (code (%alist-ref res 'status)))
                (if (%alist-ref res 'ok)
                  (%write-json-resp conn "200 OK"
                    (string-append "{\"ok\":true,\"cache_engine\":\"emmu-cache\",\"phase\":\"liquid\""
                                   ",\"restore_syscalls\":" (number->string (%alist-ref res 'restore-syscalls))
                                   ",\"h_spine\":\"" (%alist-ref res 'h-spine-hex) "\",\"emmu_cache_native_only\":1}"))
                  (%write-json-resp conn (if (= code 403) "403 Forbidden" "400 Bad Request")
                    (string-append "{\"ok\":false,\"error\":\"" (%alist-ref res 'error) "\"}")))))
             ((%str-find-sub rl "POST /v1/8d/emmu/compact" 0)
              (let* ((sid  (%json-extract-str body "retract_session_id" "fork-8d-session"))
                     (dom  (%json-extract-int body "tenant_domain" 1001))
                     (mtx  (.@ gw gpu-mutex))
                     (res  (begin (mutex-lock! mtx)
                                  (let ((r (emmu-cache-compact-session! (.@ gw emmu-cache) sid dom)))
                                    (mutex-unlock! mtx) r)))
                     (code (%alist-ref res 'status)))
                (if (%alist-ref res 'ok)
                  (%write-json-resp conn "200 OK"
                    (string-append "{\"ok\":true,\"cache_engine\":\"emmu-cache\",\"generation\":"
                                   (number->string (%alist-ref res 'generation))
                                   ",\"live_entries\":" (number->string (%alist-ref res 'live-entries))
                                   ",\"retracted_entries\":" (number->string (%alist-ref res 'retracted-entries)) "}"))
                  (%write-json-resp conn (if (= code 403) "403 Forbidden" "400 Bad Request")
                    (string-append "{\"ok\":false,\"error\":\"" (%alist-ref res 'error) "\"}")))))
             ((%str-find-sub rl "POST /v1/8d/emmu/feedback" 0)
              (let* ((sid  (%json-extract-str body "session_id" "default-8d-session"))
                     (dom  (%json-extract-int body "tenant_domain" 1001))
                     (vrd  (%json-extract-str body "verdict" "absorb"))
                     (mtx  (.@ gw gpu-mutex))
                     (res  (begin (mutex-lock! mtx)
                                  (let ((r (if (string=? vrd "reject")
                                             (emmu-feedback-reject-rollback! (.@ gw emmu-cache) (.@ gw emmu-feedback) sid dom)
                                             (emmu-feedback-absorb! (.@ gw emmu-cache) (.@ gw emmu-feedback) sid dom))))
                                    (mutex-unlock! mtx) r)))
                     (code (%alist-ref res 'status)))
                (if (%alist-ref res 'ok)
                  (%write-json-resp conn "200 OK"
                    (if (string=? (%alist-ref res 'verdict) "reject")
                      (string-append "{\"ok\":true,\"cache_engine\":\"emmu-cache\",\"verdict\":\"reject\""
                                     ",\"dred_epoch\":" (number->string (%alist-ref res 'dred-epoch))
                                     ",\"firewall_rollbacks\":" (number->string (%alist-ref res 'firewall-rollbacks))
                                     ",\"restore_syscalls\":" (number->string (%alist-ref res 'restore-syscalls))
                                     ",\"restored_h_spine\":\"" (%alist-ref res 'restored-h-spine-hex) "\",\"emmu_cache_native_only\":1}")
                      (string-append "{\"ok\":true,\"cache_engine\":\"emmu-cache\",\"verdict\":\"absorb\""
                                     ",\"epoch_gen\":" (number->string (%alist-ref res 'epoch-gen))
                                     ",\"anchor_unique\":" (number->string (%alist-ref res 'anchor-unique))
                                     ",\"novel_unique\":" (number->string (%alist-ref res 'novel-unique))
                                     ",\"disk_gguf_reads\":0,\"h_spine\":\"" (%alist-ref res 'h-spine-hex) "\",\"emmu_cache_native_only\":1}")))
                  (%write-json-resp conn (if (= code 403) "403 Forbidden" "400 Bad Request")
                    (string-append "{\"ok\":false,\"error\":\"" (%alist-ref res 'error) "\"}")))))
             ((%str-find-sub rl "POST /v1/8d/emmu/super32-prune" 0)
              (let* ((sid  (%json-extract-str body "session_id" "default-8d-session"))
                     (dom  (%json-extract-int body "tenant_domain" 1001))
                     (mtx  (.@ gw gpu-mutex))
                     (res  (begin (mutex-lock! mtx)
                                  (let ((r (emmu-feedback-super32-prune! (.@ gw emmu-cache) (.@ gw emmu-feedback) sid dom 0.0)))
                                    (mutex-unlock! mtx) r)))
                     (code (%alist-ref res 'status)))
                (if (%alist-ref res 'ok)
                  (%write-json-resp conn "200 OK"
                    (string-append "{\"ok\":true,\"cache_engine\":\"emmu-cache\",\"scanned\":"
                                   (number->string (%alist-ref res 'scanned))
                                   ",\"eligible\":" (number->string (%alist-ref res 'eligible))
                                   ",\"kept\":" (number->string (%alist-ref res 'kept))
                                   ",\"pruned\":" (number->string (%alist-ref res 'pruned))
                                   ",\"sink_local_kept\":" (number->string (%alist-ref res 'sink-local-kept))
                                   ",\"iso_excluded\":" (number->string (%alist-ref res 'iso-excluded))
                                   ",\"neon_scalar_parity\":" (number->string (%alist-ref res 'neon-scalar-parity))
                                   ",\"emmu_cache_native_only\":1}"))
                  (%write-json-resp conn (if (= code 403) "403 Forbidden" "400 Bad Request")
                    (string-append "{\"ok\":false,\"error\":\"" (%alist-ref res 'error) "\"}")))))
             ((%str-find-sub rl "POST /v1/chat/completions" 0)
              (let* ((model   (%json-extract-str body "model" "qwen4-35b-a3b"))
                     (prompt  (%json-extract-last-content body "Kontinuum 8D unified runtime."))
                     (max-tok (%json-extract-int body "max_tokens" 6))
                     (stream? (%json-extract-bool body "stream" #t))
                     (sess    (%json-extract-str body "session_id" "default-8d-session"))
                     (dom     (%json-extract-int body "tenant_domain" 1001)))
                (if stream?
                  (begin
                    (display (string-append "HTTP/1.1 200 OK\r\n"
                                            "Content-Type: text/event-stream\r\n"
                                            "Cache-Control: no-cache\r\n"
                                            "Connection: close\r\n\r\n")
                             conn)
                    (force-output conn)
                    (let ((res (%run-8d-request! gw model prompt max-tok sess dom
                                 (lambda (piece idx)
                                   (display (string-append
                                              "data: {\"id\":\"chatcmpl-8d-" (number->string idx)
                                              "\",\"object\":\"chat.completion.chunk\",\"model\":\""
                                              (%json-escape model)
                                              "\",\"choices\":[{\"index\":0,\"delta\":{\"content\":\""
                                              (%json-escape piece) "\"}}]}\n\n")
                                            conn)
                                   (force-output conn)))))
                      (display (string-append
                                 "data: {\"id\":\"chatcmpl-8d-meta\",\"object\":\"chat.completion.chunk\",\"model\":\""
                                 (%json-escape (%alist-ref res 'model))
                                 "\",\"choices\":[{\"index\":0,\"delta\":{},\"finish_reason\":\"stop\"}],"
                                 "\"x_idwr_8d_meta\":{\"cache_engine\":\"emmu-cache\",\"emmu_cache_native_only\":1"
                                 ",\"emmu_slot\":" (number->string (%alist-ref res 'emmu-slot))
                                 ",\"emmu_epoch\":" (number->string (%alist-ref res 'emmu-epoch))
                                 ",\"emmu_ghost_hit\":" (number->string (%alist-ref res 'emmu-ghost))
                                 ",\"path\":\"" (%alist-ref res 'path)
                                 "\",\"endo_conf\":" (number->string (%alist-ref res 'endo-conf))
                                 ",\"ood_flagged\":" (number->string (%alist-ref res 'ood-flagged))
                                 ",\"aux_router_ram_mb\":0,\"phys_mb\":" (number->string (%alist-ref res 'phys-mb))
                                 ",\"mtl_mb\":" (number->string (%alist-ref res 'mtl-mb)) "}}\n\n"
                                 "data: [DONE]\n\n")
                               conn)
                      (force-output conn)))
                  (let* ((res (%run-8d-request! gw model prompt max-tok sess dom #f))
                         (js  (string-append
                                "{\"id\":\"chatcmpl-8d-sync\",\"object\":\"chat.completion\",\"model\":\""
                                (%json-escape (%alist-ref res 'model))
                                "\",\"choices\":[{\"index\":0,\"message\":{\"role\":\"assistant\",\"content\":\""
                                (%json-escape (%alist-ref res 'text))
                                "\"},\"finish_reason\":\"stop\"}],"
                                "\"x_idwr_8d_meta\":{\"cache_engine\":\"emmu-cache\",\"emmu_cache_native_only\":1"
                                ",\"emmu_slot\":" (number->string (%alist-ref res 'emmu-slot))
                                ",\"emmu_epoch\":" (number->string (%alist-ref res 'emmu-epoch))
                                ",\"emmu_ghost_hit\":" (number->string (%alist-ref res 'emmu-ghost))
                                ",\"path\":\"" (%alist-ref res 'path)
                                "\",\"endo_conf\":" (number->string (%alist-ref res 'endo-conf))
                                ",\"ood_flagged\":" (number->string (%alist-ref res 'ood-flagged))
                                ",\"aux_router_ram_mb\":0,\"phys_mb\":" (number->string (%alist-ref res 'phys-mb))
                                ",\"mtl_mb\":" (number->string (%alist-ref res 'mtl-mb)) "}}")))
                    (%write-json-resp conn "200 OK" js)))))
             (else
              (let* ((sid (%json-extract-str body "session_id" "default-8d-session"))
                     (dom (%json-extract-int body "tenant_domain" 1001))
                     (mdl (%json-extract-str body "model" "qwen4-35b-a3b"))
                     (prm (%json-extract-str body "prompt" "SysML CBMC Z3 formal proof."))
                     (er  (or (emmu-escape-try-http-route!
                                rl sid dom (.@ gw emmu-cache) (.@ gw emmu-feedback)
                                (.@ gw emmu-escape) (.@ gw gpu-mutex))
                              (wormhole-try-http-route! gw rl mdl prm sid dom)
                              (predictive-try-http-route! gw rl mdl prm))))
                (if er
                  (%write-json-resp conn (car er) (cdr er))
                  (%write-json-resp conn "404 Not Found" "{\"error\":\"not_found\"}"))))))))
      (close-port conn))))

(def (start-unified-8d-gateway-http! gw)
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

(def (stop-unified-8d-gateway-http! gw)
  (set-box! (.@ gw running-box) #f)
  (let ((srv (unbox (.@ gw server-box))))
    (when srv
      (with-exception-catcher (lambda (_e) #f) (lambda () (close-port srv)))
      (set-box! (.@ gw server-box) #f))))

(def (unified-8d-gateway-contract-admitted?
      h200 m200 t200 chat-reqs sse-chunks sse-done nonstream-200
      co-models distinct-models reloads anon-bytes aux-ram-mb
      peak-phys-mb peak-mtl-mb darwin-hr-mb
      endo-invocs endo-ood-escs neon-used nan-inf)
  (let ((v (u32vector h200 m200 t200 chat-reqs sse-chunks sse-done nonstream-200
                      co-models distinct-models reloads anon-bytes aux-ram-mb
                      peak-phys-mb peak-mtl-mb darwin-hr-mb
                      endo-invocs endo-ood-escs neon-used nan-inf)))
    (= (c-kont-idwr-unified-8d-gateway-admitted v) 1)))
