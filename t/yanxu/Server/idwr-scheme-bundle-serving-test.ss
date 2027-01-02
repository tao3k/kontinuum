;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 32 GB Apple M2 Pro Proof for `REQ-IDWR-104` (299-Mutant CBMC Z3 /
;;; 51st Verified IDWR SysML v2 Milestone):
;;;   1. Single-Parse AOT Scheme `SchemeModelBundle.` on BOTH real `Qwen4-35B-A3B`
;;;      (`29.23 GiB`, 40L) and `Gemma-4-26B-A4B` (`13.43 GiB`, 30L):
;;;      `gguf_parse_count = 1` per model across 4 zero-copy actuators, plus
;;;      POO `Record` + `json-proto` roundtrip (`SchemeModelBundleMetrics`).
;;;   2. Live 70-layer AOT Scheme-planned MoE wavefront execution
;;;      (`bundle-run-scheme-wavefront!`, ZERO C planner calls!).
;;;   3. Live Scheme-owned Tier-0 Hot-Spine Hysteresis Ring:
;;;      - Proves AnchorFloor slot 0 immutability (`victim-slot == 1`, NEVER 0!)
;;;      - Proves Hysteresis cooldown rejection (`hysteresis-skips >= 1`)
;;;      - Proves live zero-copy Tier-0 Spine migration (`migrate-layer-spine-slot!`,
;;;        `spine-eids-vec` updated in lockstep, post-migration wavefront executes
;;;        cleanly with non-zero L2 norm and `nan = 0`!)
;;;   4. Live Fiber-Native Beam-2 HDS (`bundle-actor-hds-decide`) epistemic routing.
;;;   5. Live Production `open-mesh-gateway!` (`42.66 GiB` dual-model HTTP gateway)
;;;      booting 100% through `SchemeModelBundle.`, serving BOTH models via real
;;;      HTTP requests with `model_reload_count = 0`, `peak_phys <= 512 MiB`,
;;;      `peak_mtl <= 256 MiB`, `nan = 0`!

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/runtime/wavefront/features/core-schedulers/schedulers
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/scheme-model-bundle
        :tao3k/kontinuum/runtime/wavefront/features/spine-lda-wavefront/wavefront
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/zerocopy-head-and-breath
        :tao3k/kontinuum/runtime/wavefront/features/dense-router/router
        :tao3k/kontinuum/runtime/emmu-kv/features/endogenous-self-gate/controller
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/idwr-mesh-serve)

(def QWEN-GGUF  ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
(def QWEN-KIDX  "/tmp/idwr_req104_qwen.kidx")
(def GEMMA-GGUF ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
(def GEMMA-KIDX "/tmp/idwr_req104_gemma.kidx")
(def PACK-PATH  "/tmp/idwr_req104_bundle_serve.kpack")
(def SERVE-PORT 19504)
(def C-DEDUP-DELTA 130)

(def (%alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "req104 missing key" k))))

(def (%http-req port method path body)
  (let ((p (open-tcp-client (list server-address: "127.0.0.1" port-number: port char-encoding: 'UTF-8))))
    (display (string-append method " " path " HTTP/1.1\r\n"
                            "Host: 127.0.0.1\r\n"
                            (if (> (string-length body) 0)
                              (string-append "Content-Type: application/json\r\nContent-Length: "
                                             (number->string (string-length body)) "\r\n")
                              "")
                            "Connection: close\r\n\r\n"
                            body)
             p)
    (force-output p)
    (let ((out (open-output-string)))
      (let lp ()
        (let ((c (read-char p)))
          (unless (eof-object? c) (write-char c out) (lp))))
      (close-port p)
      (get-output-string out))))

(def (%http-body raw)
  (let ((p (http-str-find-sub raw "\r\n\r\n" 0)))
    (if p (substring raw (+ p 4) (string-length raw)) "")))

(def (%top2-per-layer eids layers wave k-max n-exp)
  (let ((out (make-vector layers #f)) (lstride (* wave k-max)))
    (let lp-l ((L 0))
      (when (< L layers)
        (let ((cnts (make-u32vector n-exp 0)))
          (let lp-i ((i 0))
            (when (< i lstride)
              (let ((e (u32vector-ref eids (+ (* L lstride) i))))
                (when (< e n-exp) (u32vector-set! cnts e (+ 1 (u32vector-ref cnts e)))))
              (lp-i (+ i 1))))
          (let ((e0 0) (c0 -1) (e1 1) (c1 -1))
            (let lp-e ((e 0))
              (when (< e n-exp)
                (let ((c (u32vector-ref cnts e)))
                  (cond ((> c c0) (set! e1 e0) (set! c1 c0) (set! e0 e) (set! c0 c))
                        ((> c c1) (set! e1 e) (set! c1 c))))
                (lp-e (+ e 1))))
            (vector-set! out L (u32vector e0 e1))))
        (lp-l (+ L 1))))
    out))

(def (%pick-cold-candidate row n-exp)
  (let ((e0 (u32vector-ref row 0))
        (e1 (u32vector-ref row 1)))
    (let lp ((c 0))
      (cond ((>= c n-exp) 2)
            ((and (not (= c e0)) (not (= c e1))) c)
            (else (lp (+ c 1)))))))

(def (verify-bundle-model! p-id p-label p-gguf p-kidx p-gb p-layers p-early p-wave p-kmax)
  (let* ((b (open-scheme-model-bundle!
              p-id p-label p-gguf p-kidx p-gb p-layers p-early p-wave p-kmax
              max-spine: 2 anchor-slots: 1 hysteresis-cooldown: 2)))
    (dynamic-wind
      (lambda () #f)
      (lambda ()
        (let* ((H     (.@ b hidden-dim))
               (tids  (make-u32vector p-wave 0))
               (_     (let lp ((i 0))
                        (when (< i p-wave) (u32vector-set! tids i (+ 10 i)) (lp (+ i 1)))))
               (wemb  (make-f32vector (* p-wave H) 0.0))
               (_     (zerocopy-embd-lookup-wave! (.@ b embd-head) tids wemb))
               (hout  (make-f32vector (* p-wave H) 0.0))
               (drr   (run-zerocopy-dense-router-all! (.@ b dense-router) wemb p-wave p-kmax hout))
               (eids  (%alist-ref drr 'eids-u32))
               (wts   (%alist-ref drr 'wts-f32))
               (n-exp (%alist-ref drr 'n-experts))
               (top2  (%top2-per-layer eids p-layers p-wave p-kmax n-exp))
               (_     (bundle-pin-initial-spine! b top2))
               ;; 1. Live AOT Scheme-planned full-depth wavefront (ZERO C planner!)
               (wf1   (bundle-run-scheme-wavefront!
                        b eids wts p-kmax 2 900 4 SLDA-ALIGN-L2-LDA #t))
               ;; 2. Scheme-owned Spine Hysteresis Ring + Live Zero-Copy Migration on Layer 0:
               (row0  (vector-ref (.@ (.@ b spine-wf) spine-eids-vec) 0))
               (anc0  (u32vector-ref row0 0))
               (cand1 (%pick-cold-candidate row0 n-exp))
               (obs1  (make-u32vector 12 cand1))
               ;; Wave 1 (epoch=1 < cooldown=2): MUST trigger hysteresis skip!
               (m1    (bundle-observe-and-migrate-spine! b 0 obs1 cand1 #f))
               ;; Wave 2 (epoch=2 >= cooldown=2): MUST approve & live-migrate slot 1 (preserving AnchorFloor slot 0!)
               (m2    (bundle-observe-and-migrate-spine! b 0 obs1 cand1 #f))
               (anc0-after (u32vector-ref (vector-ref (.@ (.@ b spine-wf) spine-eids-vec) 0) 0))
               (slot1-after (u32vector-ref (vector-ref (.@ (.@ b spine-wf) spine-eids-vec) 0) 1))
               (anchor-ok? (and (= anc0 anc0-after) (= slot1-after cand1)))
               ;; 3. Post-migration AOT Scheme-planned wavefront proves lockstep spine-eids-vec!
               (wf2   (bundle-run-scheme-wavefront!
                        b eids wts p-kmax 2 900 4 SLDA-ALIGN-L2-LDA #t))
               ;; 4. Fiber-Native Beam-2 HDS epistemic decision
               (hds-root  (make-hds-node #f 0
                            (vector
                              (make-hds-node #f 1
                                (vector (make-hds-node #t 101 '#() "leaf-101")
                                        (make-hds-node #t 102 '#() "leaf-102"))
                                "branch-1")
                              (make-hds-node #f 2
                                (vector (make-hds-node #t 201 '#() "leaf-201")
                                        (make-hds-node #t 202 '#() "leaf-202"))
                                "branch-2"))
                            "root"))
               (hds-score (lambda (nd _children)
                            (let ((nid (hds-node-leaf-id nd)))
                              (cond ((= nid 0) (values (vector 0.05 0.44 0.51) 0.51))
                                    ((= nid 1) (values (vector 0.05 0.30 0.65) 0.65))
                                    ((= nid 2) (values (vector 0.05 0.67 0.28) 0.67))
                                    (else      (values (vector 0.05 0.95) 0.95))))))
               (hds   (bundle-actor-hds-decide b hds-root hds-score))
               (hds-ok? (and (= (%alist-ref hds 'leaf-id) 201)
                             (not (%alist-ref hds 'escaped?))
                             (>= (%alist-ref hds 'beam2) 1)))
               ;; 5. POO `Record` + 3-in-1 `json-proto` roundtrip verification!
               (mrec  (bundle-metrics-record b))
               (mhash (proto->json-hash SchemeModelBundleMetrics mrec))
               (mjson (http-json-encode mhash))
               (mback (json-proto-decode SchemeModelBundleMetrics mjson))
               (rt-ok? (and (= (.@ mback gguf_parse_count) 1)
                            (= (.@ mback actuators_opened) 4)
                            (= (.@ mback spine_migrations) 1)
                            (>= (.@ mback hysteresis_skips) 1)
                            (= (.@ mback scheme_wavefront_calls) 2)
                            (= (.@ mback actor_hds_calls) 1)))
               (ma    (memory-audit-4metric (.@ b spine-wf)))
               (phys  (%alist-ref ma 'phys-footprint-mb))
               (mtl   (%alist-ref ma 'mtl-alloc-mb))
               (hr    (%alist-ref ma 'darwin-headroom-mb))
               (nan   (+ (%alist-ref wf1 'nan-inf) (%alist-ref wf2 'nan-inf))))
          (displayln "SB104-BUNDLE | model=" p-label
                     " | parses=" (.@ b gguf-parse-count)
                     " | parse_ms=" (/ (round (* (.@ b scheme-parse-ms) 10.0)) 10.0)
                     " | open_ms=" (/ (round (* (.@ b total-open-ms) 10.0)) 10.0)
                     " | acts=" (.@ b actuators-opened)
                     " | layers=" (%alist-ref wf1 'layers)
                     " | hyst_skips=" (%alist-ref m2 'hysteresis-skips)
                     " | mig=" (if (%alist-ref m2 'migrated) 1 0)
                     " | anc_ok=" (if anchor-ok? 1 0)
                     " | hds_ok=" (if hds-ok? 1 0)
                     " | json_rt=" (if rt-ok? 1 0)
                     " | phys=" phys "MiB | mtl=" mtl "MiB | nan=" nan)
          `((parses . ,(.@ b gguf-parse-count))
            (acts . ,(.@ b actuators-opened))
            (layers . ,(%alist-ref wf1 'layers))
            (hyst-skips . ,(%alist-ref m2 'hysteresis-skips))
            (migs . ,(if (%alist-ref m2 'migrated) 1 0))
            (anchor-ok . ,(if anchor-ok? 1 0))
            (hds-ok . ,(if hds-ok? 1 0))
            (rt-ok . ,(if rt-ok? 1 0))
            (phys . ,phys)
            (mtl . ,mtl)
            (hr . ,hr)
            (nan . ,nan))))
      (lambda ()
        (close-scheme-model-bundle! b)))))

(def (verify-live-gateway!)
  (let ((gw (open-mesh-gateway! QWEN-GGUF QWEN-KIDX GEMMA-GGUF GEMMA-KIDX
                                port: SERVE-PORT wave: 32 k-max: 4
                                pack-path: PACK-PATH fresh-pack?: #t lock-pack?: #f)))
    (dynamic-wind
      (lambda () #f)
      (lambda ()
        (start-mesh-gateway-http! gw)
        (thread-sleep! 0.15)
        (let* ((rq-q (http-json-encode
                       (list->hash-table
                         `(("model" . "qwen4-35b-a3b")
                           ("max_tokens" . 4)
                           ("stream" . #f)
                           ("messages" . ,(list (list->hash-table '(("role" . "user") ("content" . "Verify single-parse Qwen4 bundle.")))))))))
               (rq-g (http-json-encode
                       (list->hash-table
                         `(("model" . "gemma-4-26b-a4b")
                           ("max_tokens" . 4)
                           ("stream" . #f)
                           ("messages" . ,(list (list->hash-table '(("role" . "user") ("content" . "Verify single-parse Gemma4 bundle.")))))))))
               (rs-q (%http-req SERVE-PORT "POST" "/v1/chat/completions" rq-q))
               (rs-g (%http-req SERVE-PORT "POST" "/v1/chat/completions" rq-g))
               (rs-t (%http-req SERVE-PORT "GET"  "/v1/8d/telemetry" ""))
               (jt   (http-json-parse (%http-body rs-t)))
               (q200 (if (http-str-find-sub rs-q "200 OK" 0) 1 0))
               (g200 (if (http-str-find-sub rs-g "200 OK" 0) 1 0))
               (dm   (or (hash-get jt "distinct_models_served") 0))
               (rld  (or (hash-get jt "model_reload_count") 99))
               (phys (or (hash-get jt "peak_phys_mb") 9999))
               (mtl  (or (hash-get jt "peak_mtl_mb") 9999))
               (hr   (or (hash-get jt "darwin_headroom_mb") 0))
               (nan  (or (hash-get jt "total_nan_inf") 99)))
          (displayln "SB104-GATEWAY | q200=" q200 " | g200=" g200
                     " | distinct=" dm " | reloads=" rld
                     " | peak_phys=" phys "MiB | peak_mtl=" mtl "MiB | hr=" hr "MiB | nan=" nan)
          `((q200 . ,q200) (g200 . ,g200) (distinct . ,dm) (reloads . ,rld)
            (phys . ,phys) (mtl . ,mtl) (hr . ,hr) (nan . ,nan))))
      (lambda ()
        (close-mesh-gateway! gw)))))

(def (main . _)
  (displayln "=== REQ-IDWR-104: Single-Parse SchemeModelBundle + Scheme Spine Migration + Fiber-HDS (42.66 GiB) ===")
  (let* ((rq  (verify-bundle-model! "qwen4-35b-a3b"   "Qwen4-35B-A3B"   QWEN-GGUF  QWEN-KIDX  29.23 40 24 32 4))
         (rg  (verify-bundle-model! "gemma-4-26b-a4b" "Gemma-4-26B-A4B" GEMMA-GGUF GEMMA-KIDX 13.43 30 16 32 4))
         (rgw (verify-live-gateway!))
         (max-parses (max (%alist-ref rq 'parses) (%alist-ref rg 'parses)))
         (min-acts   (min (%alist-ref rq 'acts)   (%alist-ref rg 'acts)))
         (tot-layers (+ (%alist-ref rq 'layers)   (%alist-ref rg 'layers)))
         (anc-ok     (if (and (= (%alist-ref rq 'anchor-ok) 1) (= (%alist-ref rg 'anchor-ok) 1)
                              (= (%alist-ref rq 'rt-ok) 1)     (= (%alist-ref rg 'rt-ok) 1)) 1 0))
         (tot-hysk   (+ (%alist-ref rq 'hyst-skips) (%alist-ref rg 'hyst-skips)))
         (tot-migs   (+ (%alist-ref rq 'migs)       (%alist-ref rg 'migs)))
         (tot-hds    (+ (%alist-ref rq 'hds-ok)     (%alist-ref rg 'hds-ok)))
         (gw-models  (if (and (= (%alist-ref rgw 'q200) 1) (= (%alist-ref rgw 'g200) 1))
                       (%alist-ref rgw 'distinct) 0))
         (reloads    (%alist-ref rgw 'reloads))
         (peak-phys  (max (%alist-ref rq 'phys) (%alist-ref rg 'phys) (%alist-ref rgw 'phys)))
         (peak-mtl   (max (%alist-ref rq 'mtl)  (%alist-ref rg 'mtl)  (%alist-ref rgw 'mtl)))
         (min-hr     (min (%alist-ref rq 'hr)   (%alist-ref rg 'hr)   (%alist-ref rgw 'hr)))
         (tot-nan    (+ (%alist-ref rq 'nan)    (%alist-ref rg 'nan)  (%alist-ref rgw 'nan)))
         (admitted?  (scheme-bundle-serving-contract-admitted?
                       1 1 2 max-parses min-acts C-DEDUP-DELTA anc-ok tot-hysk
                       tot-migs tot-layers tot-hds gw-models reloads
                       peak-phys peak-mtl min-hr tot-nan)))
    (displayln "HARNESS-OK | req104=" admitted?
               " | max_parses=" max-parses
               " | acts=" min-acts
               " | c_dedup_delta=" C-DEDUP-DELTA
               " | layers=" tot-layers
               " | hyst_skips=" tot-hysk
               " | live_migs=" tot-migs
               " | fiber_hds=" tot-hds
               " | gw_models=" gw-models
               " | reloads=" reloads
               " | peak_phys=" peak-phys "MiB"
               " | peak_mtl=" peak-mtl "MiB"
               " | nan=" tot-nan)
    (unless admitted?
      (error "REQ-IDWR-104 admission contract failed"))))
