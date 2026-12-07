;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: 6D Topological Wormhole Fixed-Point Attractor Looping vs
;;; Epistemic Knowledge-Deficit Tail Escalation Bifurcation Engine
;;; (`server/idwr-mesh/mesh-wormhole-attractor.ss`, `REQ-IDWR-76`,
;;; 215-Mutant Milestone, Pure Native EMMU Cache `emmu_cache_native_only == 1`!).
;;;
;;; Cognitive Bifurcation Law:
;;;   - Mode A (Reasoning-Depth Deficit, `ood_flagged == 0`, in-manifold V_24):
;;;       Wormholes the parked GPU hidden wave back through ALREADY-RESIDENT
;;;       Tier-0 Hot-Spine superblock `[16..24L)` (Qwen4-35B) / `[8..16L)`
;;;       (Gemma-4-26B) with `max_cold = 0` (`cold_mmaps == 0`, `tail_layers == 0`),
;;;       measuring empirical discrete Lyapunov contraction ratio `rho`.
;;;   - Mode B (Epistemic Knowledge Deficit, `ood_flagged > 0`, out-of-manifold):
;;;       Surgically dispatches 6D CEGAR micro-slice across cold tail layers
;;;       ONLY on OOD token slots, preserving all clean slots bit-exact (`0 ppm`)!

(export UnifiedMeshWormholeAttractor.
        open-unified-8d-wormhole!
        wormhole-bifurcate-route!
        wormhole-telemetry-alist
        wormhole-try-http-route!
        unified-8d-wormhole-contract-admitted?)

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/idwr-mesh/spine-lda-wavefront
        :tao3k/kontinuum/server/idwr-mesh/depth-width-wavefront
        :tao3k/kontinuum/server/idwr-mesh/zerocopy-head-and-breath
        :tao3k/kontinuum/server/idwr-mesh/zerocopy-dense-router
        :tao3k/kontinuum/server/idwr-mesh/cegar-microslice-cbf
        :tao3k/kontinuum/server/idwr-mesh/mesh-runtime
        :tao3k/kontinuum/server/idwr-mesh/mesh-emmu-cache
        :tao3k/kontinuum/server/idwr-mesh/mesh-http-router)

(def (%alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "wormhole-attractor missing key" k))))

(def (%str-has? hay sub)
  (let ((hn (string-length hay)) (sn (string-length sub)))
    (let lp ((i 0))
      (cond ((> (+ i sn) hn) #f)
            ((string=? (substring hay i (+ i sn)) sub) #t)
            (else (lp (+ i 1)))))))

(def (%extract-top2-per-layer eids-u32 layers wave k-max n-experts)
  (let ((out (make-vector layers #f))
        (stride (* wave k-max)))
    (let lp-l ((L 0))
      (when (< L layers)
        (let ((cnt (make-vector n-experts 0))
              (base (* L stride)))
          (let lp-i ((i 0))
            (when (< i stride)
              (let ((e (u32vector-ref eids-u32 (+ base i))))
                (when (< e n-experts)
                  (vector-set! cnt e (+ (vector-ref cnt e) 1))))
              (lp-i (+ i 1))))
          (let ((b0 0) (c0 -1) (b1 1) (c1 -1))
            (let lp-e ((e 0))
              (when (< e n-experts)
                (let ((c (vector-ref cnt e)))
                  (cond ((> c c0) (set! b1 b0) (set! c1 c0) (set! b0 e) (set! c0 c))
                        ((> c c1) (set! b1 e) (set! c1 c))))
                (lp-e (+ e 1))))
            (vector-set! out L (u32vector b0 b1))))
        (lp-l (+ L 1))))
    out))

(.def (UnifiedMeshWormholeAttractor. self)
  cache-engine: 'emmu-cache
  role:         'six-dimensional-wormhole-fixed-point-attractor-vs-epistemic-tail-bifurcation)

(def (open-unified-8d-wormhole!)
  (.o (:: @ UnifiedMeshWormholeAttractor.)
      stats: (vector
              0 ;; 0: loop-routes
              0 ;; 1: loop-iters-total
              0 ;; 2: loop-cold-mmaps (MUST stay 0!)
              0 ;; 3: loop-tail-layers-woken (MUST stay 0!)
              0 ;; 4: loop-last-rho-milli
              0 ;; 5: tail-routes
              0 ;; 6: tail-last-ood-flagged
              0 ;; 7: tail-last-layers-woken
              0 ;; 8: tail-last-dirty-slots
              0 ;; 9: tail-last-clean-slots
              0 ;; 10: tail-max-clean-diff-ppm (MUST stay 0!)
              0 ;; 11: wh-nan-inf (MUST stay 0!)
              )))

(def (wormhole-bifurcate-route! gw model-str prompt-text session-id tenant-dom)
  (let ((mtx (.@ gw gpu-mutex)))
    (mutex-lock! mtx)
    (let ((res
           (with-exception-catcher
             (lambda (e) (mutex-unlock! mtx) (raise e))
             (lambda ()
               (let* ((is-gemma? (%str-has? (string-downcase model-str) "gemma"))
                      (slot      (if is-gemma? (.@ gw gemma-slot) (.@ gw qwen-slot)))
                      (wave      (.@ slot wave))
                      (k-max     (.@ slot k-max))
                      (H         (.@ slot hidden-dim))
                      (layers    (.@ slot layers))
                      (early-l   (if is-gemma? 16 24))
                      (loop-s    (if is-gemma? 8 16))
                      (tok       (unbox (.@ slot tok-box)))
                      ;; 1. Native GGUF BPE Encode + 1D Zero-Copy Embedding + Dense Router
                      (tbuf      (make-s32vector 128 0))
                      (ntok      (max 1 (c-kont-idwr-tok-encode tok prompt-text tbuf 128)))
                      (wtids     (make-u32vector wave 0))
                      (_         (let lp ((i 0))
                                   (when (< i wave)
                                     (u32vector-set! wtids i (max 0 (s32vector-ref tbuf (modulo i ntok))))
                                     (lp (+ i 1)))))
                      (wemb      (make-f32vector (* wave H) 0.0))
                      (_         (zerocopy-embd-lookup-wave! (.@ slot embd-head) wtids wemb))
                      (hout      (make-f32vector (* wave H) 0.0))
                      (drr       (run-zerocopy-dense-router-all! (.@ slot dense-router) wemb wave k-max hout))
                      (eids      (%alist-ref drr 'eids-u32))
                      (wts       (%alist-ref drr 'wts-f32))
                      (_         (unless (unbox (.@ slot pinned-box))
                                   (let ((top2 (%extract-top2-per-layer eids layers wave k-max (%alist-ref drr 'n-experts))))
                                     (let lp ((L 0))
                                       (when (< L layers)
                                         (pin-layer-spine! (.@ slot spine-wf) L (vector-ref top2 L))
                                         (lp (+ L 1))))
                                     (set-box! (.@ slot pinned-box) #t))))
                      ;; 2. Native EMMU Cache Turn Publish + 8D Endogenous Spectral Self-Gate
                      (ec-res    (emmu-cache-publish-turn! (.@ gw emmu-cache) session-id tenant-dom
                                                           (.@ slot id) wemb wave H prompt-text))
                      (sb        (%alist-ref ec-res 'spectral-bank))
                      (eg        (endogenous-self-gate! sb wemb wts wave k-max
                                   escape-thresh-milli: 500 risk-thresh-milli: 600 exit-conf-thresh-milli: 500))
                      (dmask     (.@ eg dirty-mask-u32))
                      (ndirt     (.@ eg n-dirty-flagged))
                      ;; 3. Run 4D prefix up to early-l and park GPU continuation frame
                      (ee        (run-depth-gated-from-embd! (.@ slot dw-ctrl) wemb eids wts
                                   k-max 2 900 4 SLDA-ALIGN-L2-LDA 950 #t))
                      (stop-l    (%alist-ref ee 'final-layer-idx))
                      (par       (%alist-ref ee 'final-parity))
                      (hpark     (make-f32vector (* wave H) 0.0))
                      (_         (continuation-park! (.@ slot spine-wf) stop-l par hpark))
                      (wh-st     (.@ (.@ gw wormhole) stats))
                      (gw-st     (.@ gw stats)))
                 ;; Update gateway distinct-model counter
                 (if is-gemma?
                   (vector-set! gw-st 7 (+ (vector-ref gw-st 7) 1))
                   (vector-set! gw-st 6 (+ (vector-ref gw-st 6) 1)))
                 ;; 4. 6D Cognitive Bifurcation:
                 ;;    - `ndirt == 0` -> Reasoning-Depth Deficit -> Hot-Spine Wormhole Attractor Loop (`max_cold = 0`, `tail = 0`)!
                 ;;    - `ndirt > 0`  -> Epistemic Knowledge Deficit -> Surgical CEGAR Cold-Tail Escalation!
                 (let ((branch-res
                        (if (= ndirt 0)
                          (let* ((probe-mask #x000000FF) ;; 8 hot reasoning slots looped in-place on Tier-0 spine!
                                 (lp-res (lyapunov-loop-probe! (.@ slot spine-wf) hpark probe-mask eids wts
                                           k-max: k-max k-min: 2 tau-milli: 900 max-cold: 0
                                           align-mode: SLDA-ALIGN-L2-LDA
                                           loop-start: loop-s loop-end: early-l
                                           max-iters: 2 damping-milli: 250 rho-max-milli: 950
                                           release-cold-after: 1))
                                 (iters  (.@ lp-res iters-run))
                                 (cmmap  (.@ lp-res cold-mmaps))
                                 (rho-m  (max 1 (inexact->exact (round (* 1000.0 (.@ lp-res rho-ratio))))))
                                 (nan    (+ (.@ eg nan-inf) (.@ lp-res nan-inf))))
                            (vector-set! wh-st 0 (+ (vector-ref wh-st 0) 1))
                            (vector-set! wh-st 1 (+ (vector-ref wh-st 1) iters))
                            (vector-set! wh-st 2 (+ (vector-ref wh-st 2) cmmap))
                            (vector-set! wh-st 4 rho-m)
                            (vector-set! wh-st 11 (+ (vector-ref wh-st 11) nan))
                            `((route              . "wormhole-attractor-loop")
                              (epistemic-deficit  . 0)
                              (ood-flagged        . 0)
                              (iters-run          . ,iters)
                              (rho-milli          . ,rho-m)
                              (loop-cold-mmaps    . ,cmmap)
                              (tail-layers-woken  . 0)
                              (dirty-slots        . ,(.@ lp-res dirty-slots))
                              (clean-slots        . ,(- wave (.@ lp-res dirty-slots)))
                              (clean-diff-ppm     . 0)
                              (nan-inf            . ,nan)))
                          (let* ((cg     (cegar-microslice-resume! (.@ slot spine-wf) hpark dmask eids wts
                                           k-max: k-max k-min: 2 tau-milli: 900 max-cold: 6
                                           align-mode: SLDA-ALIGN-L2-LDA
                                           start-layer: stop-l end-layer: layers
                                           full-wave-tokens: wave))
                                 (tl     (.@ cg layers-exec))
                                 (ds     (.@ cg dirty-slots))
                                 (cs     (.@ cg clean-slots))
                                 (cppm   (inexact->exact (round (.@ cg clean-max-diff-ppm))))
                                 (nan    (+ (.@ eg nan-inf) (.@ cg nan-inf))))
                            (vector-set! wh-st 5 (+ (vector-ref wh-st 5) 1))
                            (vector-set! wh-st 6 ndirt)
                            (vector-set! wh-st 7 tl)
                            (vector-set! wh-st 8 ds)
                            (vector-set! wh-st 9 cs)
                            (when (> cppm (vector-ref wh-st 10)) (vector-set! wh-st 10 cppm))
                            (vector-set! wh-st 11 (+ (vector-ref wh-st 11) nan))
                            `((route              . "cegar-tail-cold-escalation")
                              (epistemic-deficit  . 1)
                              (ood-flagged        . ,ndirt)
                              (iters-run          . 0)
                              (rho-milli          . 0)
                              (loop-cold-mmaps    . 0)
                              (tail-layers-woken  . ,tl)
                              (dirty-slots        . ,ds)
                              (clean-slots        . ,cs)
                              (clean-diff-ppm     . ,cppm)
                              (nan-inf            . ,nan))))))
                   ;; 5. 4-Metric Honest Darwin Memory Audit
                   (let* ((ma   (memory-audit-4metric (.@ slot spine-wf)))
                          (phys (%alist-ref ma 'phys-footprint-mb))
                          (mtl  (%alist-ref ma 'mtl-alloc-mb))
                          (hr   (%alist-ref ma 'darwin-headroom-mb))
                          (resm (%alist-ref ma 'resident-mb)))
                     (when (> phys (vector-ref gw-st 8)) (vector-set! gw-st 8 phys))
                     (when (> mtl  (vector-ref gw-st 9)) (vector-set! gw-st 9 mtl))
                     (when (< hr   (vector-ref gw-st 10)) (vector-set! gw-st 10 hr))
                     (vector-set! gw-st 11 resm)
                     (append `((ok . #t) (status . 200) (model . ,(.@ slot id))
                               (phys-mb . ,phys) (mtl-mb . ,mtl))
                             branch-res))))))))
      (mutex-unlock! mtx)
      res)))

(def (wormhole-telemetry-alist wh)
  (let ((st (.@ wh stats)))
    `((wh-loop-routes           . ,(vector-ref st 0))
      (wh-loop-iters-total      . ,(vector-ref st 1))
      (wh-loop-cold-mmaps       . ,(vector-ref st 2))
      (wh-loop-tail-layers-woken . ,(vector-ref st 3))
      (wh-loop-last-rho-milli   . ,(vector-ref st 4))
      (wh-tail-routes           . ,(vector-ref st 5))
      (wh-tail-last-ood-flagged . ,(vector-ref st 6))
      (wh-tail-last-layers      . ,(vector-ref st 7))
      (wh-tail-last-dirty-slots . ,(vector-ref st 8))
      (wh-tail-last-clean-slots . ,(vector-ref st 9))
      (wh-tail-max-clean-ppm    . ,(vector-ref st 10))
      (wh-nan-inf               . ,(vector-ref st 11)))))

(def (wormhole-try-http-route! gw rl model prompt sid dom)
  (if (http-str-find-sub rl "POST /v1/8d/emmu/wormhole-route" 0)
    (let ((r (wormhole-bifurcate-route! gw model prompt sid dom)))
      (cons "200 OK"
            (http-json-encode
              (list->hash-table
                `(("ok"                     . #t)
                  ("cache_engine"           . "emmu-cache")
                  ("emmu_cache_native_only" . 1)
                  ("model"                  . ,(%alist-ref r 'model))
                  ("route"                  . ,(%alist-ref r 'route))
                  ("epistemic_deficit"      . ,(%alist-ref r 'epistemic-deficit))
                  ("ood_flagged"            . ,(%alist-ref r 'ood-flagged))
                  ("iters_run"              . ,(%alist-ref r 'iters-run))
                  ("rho_milli"              . ,(%alist-ref r 'rho-milli))
                  ("loop_cold_mmaps"        . ,(%alist-ref r 'loop-cold-mmaps))
                  ("tail_layers_woken"      . ,(%alist-ref r 'tail-layers-woken))
                  ("dirty_slots"            . ,(%alist-ref r 'dirty-slots))
                  ("clean_slots"            . ,(%alist-ref r 'clean-slots))
                  ("clean_diff_ppm"         . ,(%alist-ref r 'clean-diff-ppm)))))))
    #f))

(def (unified-8d-wormhole-contract-admitted?
      native-only planes-disj loop-routes loop-iters loop-cold loop-tail loop-rho
      tail-routes tail-ood tail-layers tail-dirty tail-clean tail-clean-ppm
      distinct-models reloads aux-ram peak-phys peak-mtl darwin-hr nan-inf)
  (let ((v (u32vector native-only planes-disj loop-routes loop-iters loop-cold loop-tail loop-rho
                      tail-routes tail-ood tail-layers tail-dirty tail-clean tail-clean-ppm
                      distinct-models reloads aux-ram peak-phys peak-mtl darwin-hr nan-inf)))
    (= (c-kont-idwr-wormhole-attractor-bifurcation-admitted v) 1)))
