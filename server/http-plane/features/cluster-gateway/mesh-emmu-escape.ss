;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: EMMU Escape Velocity Orchestrator × Causal Firewall
;;; Quarantine & Recovery Circuit-Breaker × 5D Bit-Plane Progressive Precision
;;; Upgrade (`server/http-plane/features/cluster-gateway/mesh-emmu-escape.ss`, `REQ-IDWR-75`,
;;; 212-Mutant , Pure Native EMMU Cache `emmu_cache_native_only == 1`!).

(export UnifiedMeshEmmuEscape.
        open-mesh-emmu-escape!
        close-mesh-emmu-escape!
        emmu-escape-execute-session!
        emmu-escape-firewall-drill!
        emmu-escape-bitplane-upgrade!
        emmu-escape-telemetry-alist
        emmu-escape-try-http-route!
        mesh-emmu-escape-contract-admitted?)

(import :std/sync/atomic :tao3k/kontinuum/std/ops/atomic-cell-ops
        (only-in :tao3k/kontinuum/std/ops/runtime-paths runtime-scratch-path)
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 with-completion-fifo-gate)
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/runtime/emmu-kv/epistemic-arena
        :tao3k/kontinuum/std/algorithms/interval-pruner
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/features/bitplane-pager/pager
        :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-cache/cache
        :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-feedback/feedback
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router)

(def E75-S32-HEAD-DIM 128)
(def E75-S32-N-BLOCKS 16)
(def E75-S32-N-SINK 2)
(def E75-S32-N-LOCAL 4)
(def E75-BP-TENSOR "blk.0.ffn_gate_up_exps.weight")
(def E75-BP-KBP    (runtime-scratch-path "idwr_gemma_bitplane.kbp"))
(def E75-BP-ROWS   256)
(def E75-BP-WAVE   16)

(def (%alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "emmu-escape missing key" k))))

(def (%slice-unit-128 heads row hdim scale)
  (let* ((d E75-S32-HEAD-DIM)
         (v (make-f32vector d 0.0))
         (base (* (modulo row 24) hdim))
         (sq (let lp ((j 0) (acc 0.0))
               (if (>= j d) acc
                 (let ((x (f32vector-ref heads (+ base (modulo j hdim)))))
                   (lp (+ j 1) (+ acc (* x x)))))))
         (inv (if (> sq 1e-12) (/ scale (sqrt sq)) scale)))
    (let lp ((j 0))
      (when (< j d)
        (f32vector-set! v j (* (f32vector-ref heads (+ base (modulo j hdim))) inv))
        (lp (+ j 1))))
    v))

(def (%populate-s32-for-escape! slab heads hdim dom)
  (let ((qvec (%slice-unit-128 heads 0 hdim 1.0))
        (cold (%slice-unit-128 heads 0 hdim -2.0)))
    (let lp ((b 0))
      (when (< b E75-S32-N-BLOCKS)
        (cond
         ((< b 2)  (interval-pruner-build-block! slab b (%slice-unit-128 heads b hdim 1.0) 1 dom 0))
         ((< b 6)  (interval-pruner-build-block! slab b qvec 1 dom 0))
         ((< b 10) (interval-pruner-build-block! slab b cold 1 dom 0))
         ((= b 10) (interval-pruner-build-block! slab b qvec 1 (+ dom 999) 0))
         ((= b 11) (interval-pruner-build-block! slab b qvec 1 dom 1))
         (else     (interval-pruner-build-block! slab b (%slice-unit-128 heads b hdim 1.0) 1 dom 0)))
        (lp (+ b 1))))
    qvec))

(def (%run-escape-raw arena slab ent dom)
  (let* ((slot  (.@ ent slot-idx))
         (hdim  (.@ ent hidden-dim))
         (heads (atomic-box-ref (.@ ent heads-box)))
         (gh16  (atomic-box-ref (.@ ent ghost-box)))
         (qvec  (%populate-s32-for-escape! slab heads hdim dom))
         ;; Ensure slot milestone is verified on Plane B before Escape Velocity attempt
         (_     (emmu-verify-milestone-direct! arena slot))
         (p-u32 (u32vector
                  dom               ;; 0: req_weaver_domain
                  slot              ;; 1: target_slot_idx
                  1                 ;; 2: requested_cognitive_fast
                  1                 ;; 3: allow_plane_b_escape
                  1                 ;; 4: allow_plane_a_jump
                  16                ;; 5: requested_draft_w (<= 63)
                  1                 ;; 6: is_moe_model
                  4                 ;; 7: moe_k_exp
                  6                 ;; 8: moe_uniq_exp
                  8                 ;; 9: expected_accept
                  256               ;; 10: b_shared_bytes (KiB)
                  128               ;; 11: b_expert_bytes (KiB)
                  256               ;; 12: total_task_tokens
                  160               ;; 13: candidate_think_elide (Plane B)
                  80                ;; 14: candidate_jump_fwd (Plane A)
                  512               ;; 15: prefill_total_tokens
                  448               ;; 16: prefill_reused_tokens (8750 bps!)
                  E75-S32-N-BLOCKS  ;; 17: s32_n_blocks
                  E75-S32-N-SINK    ;; 18: s32_n_sink
                  E75-S32-N-LOCAL)) ;; 19: s32_n_local
         (p-f64 (f64vector 0.0 96.0 1200.0)) ;; s32_thresh, calibrated_raw_tok_s, target_eff_tok_s
         (kept  (make-u32vector E75-S32-N-BLOCKS 0))
         (ou14  (make-u32vector 14 0))
         (of3   (make-f64vector 3 0.0))
         (ok    (emmu-escape-execute-direct! arena slab gh16 qvec p-u32 p-f64 kept ou14 of3)))
    (if (= ok 1)
      `((ok . #t)
        (admitted           . ,(u32vector-ref ou14 0))
        (effective-fast     . ,(u32vector-ref ou14 1))
        (plane-b-used       . ,(u32vector-ref ou14 2))
        (plane-a-used       . ,(u32vector-ref ou14 3))
        (chosen-draft-w     . ,(u32vector-ref ou14 4))
        (think-elided       . ,(u32vector-ref ou14 5))
        (jump-fwd           . ,(u32vector-ref ou14 6))
        (neural-residual    . ,(u32vector-ref ou14 7))
        (prefill-saved-bps  . ,(u32vector-ref ou14 8))
        (s32-eligible       . ,(u32vector-ref ou14 9))
        (s32-pruned         . ,(u32vector-ref ou14 10))
        (s32-kept           . ,(u32vector-ref ou14 11))
        (escape-met         . ,(u32vector-ref ou14 12))
        (ghost-hit          . ,(u32vector-ref ou14 13))
        (raw-tok-s          . ,(inexact->exact (round (f64vector-ref of3 0))))
        (eff-tok-s          . ,(inexact->exact (round (f64vector-ref of3 1))))
        (ctrl-us            . ,(inexact->exact (round (f64vector-ref of3 2)))))
      `((ok . #f) (error . "escape_execute_failed")))))

(.def (UnifiedMeshEmmuEscape. self)
  cache-engine: 'emmu-cache
  role:         'escape-velocity-firewall-circuit-breaker-and-5d-bitplane-upgrade)

(def (open-mesh-emmu-escape! p-gemma-gguf)
  (.o (:: @ UnifiedMeshEmmuEscape.)
      gemma-gguf: p-gemma-gguf
      bp-box:     (make-atomic-box #f)
      stats:      (make-atomic-fx-vector
                   0 ;; 0: esc-admitted
                   0 ;; 1: esc-velocity-met
                   0 ;; 2: esc-eff-tok-s
                   0 ;; 3: esc-ghost-hit
                   0 ;; 4: esc-s32-pruned
                   0 ;; 5: esc-prefill-saved-bps
                   0 ;; 6: fw-quarantined-tripped
                   1 ;; 7: fw-q-eff-fast (must drop to 0!)
                   1 ;; 8: fw-q-plane-b (must drop to 0!)
                   0 ;; 9: fw-reset-ok
                   0 ;; 10: fw-recovered-fast
                   0 ;; 11: fw-recovered-escape
                   1 ;; 12: bp-recompute-ops (must be 0!)
                   999999 ;; 13: bp-parity-ppm (must be 0!)
                   0 ;; 14: bp-anon-bytes (must be 0!)
                   )))

(def (close-mesh-emmu-escape! esc)
  (let ((bp (atomic-box-take! (.@ esc bp-box))))
    (when bp (close-bitplane-pager! bp))))

;; 1. Live EMMU Escape Velocity Turn Execution
(def (emmu-escape-execute-session! ec fb esc session-id tenant-domain)
  (let* ((arena (atomic-box-ref (.@ ec arena-box)))
         (slab  (atomic-box-ref (.@ fb s32-box)))
         (st    (.@ esc stats))
         (dom   (if (> tenant-domain 0) tenant-domain 1001))
         (ent   (emmu-cache-get-session ec session-id)))
    (cond
     ((not ent) `((ok . #f) (status . 404) (error . "session_not_found")))
     ((not (= (.@ ent domain) dom))
      (emmu-cache-record-tenant-reject! ec)
      `((ok . #f) (status . 403) (error . "weaver_tenant_mismatch")))
     ((not (atomic-box-ref (.@ ent heads-box)))
      `((ok . #f) (status . 409) (error . "session_not_liquid")))
     (else
      (let ((r (%run-escape-raw arena slab ent dom)))
        (if (%alist-ref r 'ok)
          (begin
            (atomic-fx-vector-set! st 0 (%alist-ref r 'admitted))
            (atomic-fx-vector-set! st 1 (%alist-ref r 'escape-met))
            (atomic-fx-vector-set! st 2 (%alist-ref r 'eff-tok-s))
            (atomic-fx-vector-set! st 3 (%alist-ref r 'ghost-hit))
            (atomic-fx-vector-set! st 4 (%alist-ref r 's32-pruned))
            (atomic-fx-vector-set! st 5 (%alist-ref r 'prefill-saved-bps))
            (cons '(status . 200) r))
          `((ok . #f) (status . 500) (error . "escape_execute_failed"))))))))

;; 2. Causal Firewall Anti-Trap Quarantine Trip -> Fail-Closed Exact0ULP -> Authorized Reset Recovery
(def (emmu-escape-firewall-drill! ec fb esc session-id tenant-domain)
  (let* ((arena (atomic-box-ref (.@ ec arena-box)))
         (slab  (atomic-box-ref (.@ fb s32-box)))
         (st    (.@ esc stats))
         (dom   (if (> tenant-domain 0) tenant-domain 1001))
         (ent   (emmu-cache-get-session ec session-id)))
    (cond
     ((not ent) `((ok . #f) (status . 404) (error . "session_not_found")))
     ((not (= (.@ ent domain) dom))
      (emmu-cache-record-tenant-reject! ec)
      `((ok . #f) (status . 403) (error . "weaver_tenant_mismatch")))
     (else
      ;; Trip firewall quarantine by recording consecutive coupled rollbacks (max 8 attempts)
      (let trip ((k 0))
        (when (and (< k 8) (= (emmu-firewall-quarantined-direct arena) 0))
          (emmu-firewall-rollback-direct! arena)
          (trip (+ k 1))))
      (let* ((q-tripped (emmu-firewall-quarantined-direct arena))
             ;; Execute escape under quarantine -> MUST fail closed (eff_fast=0, plane_b=0)!
             (rq        (%run-escape-raw arena slab ent dom))
             (q-fast    (if (%alist-ref rq 'ok) (%alist-ref rq 'effective-fast) 1))
             (q-pb      (if (%alist-ref rq 'ok) (%alist-ref rq 'plane-b-used) 1))
             ;; Authorized operator quarantine reset -> verify restored Escape Velocity!
             (rst-ok    (emmu-firewall-reset-direct! arena))
             (q-after   (emmu-firewall-quarantined-direct arena))
             (rr        (%run-escape-raw arena slab ent dom))
             (rec-fast  (if (%alist-ref rr 'ok) (%alist-ref rr 'effective-fast) 0))
             (rec-esc   (if (%alist-ref rr 'ok) (%alist-ref rr 'escape-met) 0))
             (ok?       (and (= q-tripped 1) (= q-fast 0) (= q-pb 0)
                             (= rst-ok 1) (= q-after 0) (= rec-fast 1) (= rec-esc 1))))
        (atomic-fx-vector-set! st 6 q-tripped)
        (atomic-fx-vector-set! st 7 q-fast)
        (atomic-fx-vector-set! st 8 q-pb)
        (atomic-fx-vector-set! st 9 (if (and (= rst-ok 1) (= q-after 0)) 1 0))
        (atomic-fx-vector-set! st 10 rec-fast)
        (atomic-fx-vector-set! st 11 rec-esc)
        `((ok . ,ok?) (status . ,(if ok? 200 500))
          (quarantined-tripped . ,q-tripped)
          (q-eff-fast . ,q-fast) (q-plane-b . ,q-pb)
          (reset-ok . ,(atomic-fx-vector-ref st 9))
          (recovered-fast . ,rec-fast) (recovered-escape . ,rec-esc)))))))

;; 3. 5D 16 KiB Bit-Plane Zero-Recompute Progressive Precision Upgrade on live Gemma-4 Q4_0 weights!
(def (emmu-escape-bitplane-upgrade! ec esc session-id tenant-domain)
  (let* ((st   (.@ esc stats))
         (dom  (if (> tenant-domain 0) tenant-domain 1001))
         (ent  (emmu-cache-get-session ec session-id)))
    (cond
     ((not ent) `((ok . #f) (status . 404) (error . "session_not_found")))
     ((not (= (.@ ent domain) dom))
      (emmu-cache-record-tenant-reject! ec)
      `((ok . #f) (status . 403) (error . "weaver_tenant_mismatch")))
     (else
      (let* ((gguf (.@ esc gemma-gguf))
             (bp   (atomic-box-get-or-init!
                     (.@ esc bp-box)
                     (lambda ()
                       (bitplane-split-gguf-tensor! gguf E75-BP-TENSOR E75-BP-KBP)
                       (open-bitplane-pager! E75-BP-KBP))
                     close-bitplane-pager!))
             (hdim 2816)
             (wave E75-BP-WAVE)
             (rows E75-BP-ROWS)
             ;; Build deterministic non-zero activation wave [wave x 2816] seeded from live session heads
             (hds  (atomic-box-ref (.@ ent heads-box)))
             (ehd  (.@ ent hidden-dim))
             (xwav (make-f32vector (* wave hdim) 0.0)))
        (let lp-t ((t 0))
          (when (< t wave)
            (let lp-j ((j 0))
              (when (< j hdim)
                (f32vector-set! xwav (+ (* t hdim) j)
                                (f32vector-ref hds (+ (* (modulo t 24) ehd) (modulo j ehd))))
                (lp-j (+ j 1))))
            (lp-t (+ t 1))))
        (let* ((nth  (default-bitplane-worker-threads))
               (ref  (bitplane-ref-q4-0-matmul! gguf E75-BP-TENSOR xwav wave 0 rows n-threads: nth))
               (p0   (bitplane-matmul-plane0! bp xwav wave 0 rows n-threads: nth))
               (y0   (.@ p0 y0-f32))
               (yref (.@ ref y-f32))
               (dmsk #x000000FF) ;; surgically upgrade 8/16 dirty slots via Plane-1 (0 Plane-0 recompute!)
               (p1   (bitplane-upgrade-plane1! bp xwav dmsk wave 0 rows y0 n-threads: nth))
               (yup  (.@ p1 y-f32))
               ;; Compute max relative error in ppm across upgraded dirty slots [0..7]
               (max-err 0.0)
               (max-ref 1e-6))
          (let lp-t ((t 0))
            (when (< t 8)
              (let lp-r ((r 0))
                (when (< r rows)
                  (let* ((idx (+ (* t rows) r))
                         (rv  (f32vector-ref yref idx))
                         (uv  (f32vector-ref yup idx))
                         (df  (abs (- rv uv))))
                    (when (> df max-err) (set! max-err df))
                    (when (> (abs rv) max-ref) (set! max-ref (abs rv))))
                  (lp-r (+ r 1))))
              (lp-t (+ t 1))))
          (let* ((ppm   (inexact->exact (round (* 1000000.0 (/ max-err max-ref)))))
                 (recomp (.@ p1 plane0-recompute-ops))
                 (anon  (+ (.@ p0 anon-slab-bytes) (.@ p1 anon-slab-bytes)))
                 (ok?   (and (= recomp 0) (= ppm 0) (= anon 0)
                             (= (.@ p0 nan-inf) 0) (= (.@ p1 nan-inf) 0))))
            (atomic-fx-vector-set! st 12 recomp)
            (atomic-fx-vector-set! st 13 ppm)
            (atomic-fx-vector-set! st 14 anon)
            `((ok . ,ok?) (status . ,(if ok? 200 500))
              (plane0-recompute-ops . ,recomp)
              (upgraded-parity-ppm . ,ppm)
              (anon-slab-bytes . ,anon)
              (dirty-slots . ,(.@ p1 dirty-slots))
              (plane1-bytes-streamed . ,(.@ p1 plane1-bytes-streamed))))))))))

(def (emmu-escape-telemetry-alist esc)
  (let ((st (.@ esc stats)))
    `((emmu-esc-admitted          . ,(atomic-fx-vector-ref st 0))
      (emmu-esc-velocity-met      . ,(atomic-fx-vector-ref st 1))
      (emmu-esc-eff-tok-s         . ,(atomic-fx-vector-ref st 2))
      (emmu-esc-ghost-hit         . ,(atomic-fx-vector-ref st 3))
      (emmu-esc-s32-pruned        . ,(atomic-fx-vector-ref st 4))
      (emmu-esc-prefill-saved-bps . ,(atomic-fx-vector-ref st 5))
      (emmu-fw-quarantined-tripped . ,(atomic-fx-vector-ref st 6))
      (emmu-fw-q-eff-fast         . ,(atomic-fx-vector-ref st 7))
      (emmu-fw-q-plane-b          . ,(atomic-fx-vector-ref st 8))
      (emmu-fw-reset-ok           . ,(atomic-fx-vector-ref st 9))
      (emmu-fw-recovered-fast     . ,(atomic-fx-vector-ref st 10))
      (emmu-fw-recovered-escape   . ,(atomic-fx-vector-ref st 11))
      (emmu-bp-recompute-ops      . ,(atomic-fx-vector-ref st 12))
      (emmu-bp-parity-ppm         . ,(atomic-fx-vector-ref st 13))
      (emmu-bp-anon-bytes         . ,(atomic-fx-vector-ref st 14)))))

;; Thin HTTP route dispatcher keeping `mesh-gateway.ss` compact (< 800L!).
;; Returns `(status-str . json-body)` if handled, or `#f` otherwise.
(def (emmu-escape-try-http-route! rl sid dom ec fb esc mtx)
  (cond
   ((http-rl-match? rl "POST" "/v1/8d/emmu/escape")
    (let* ((res (with-completion-fifo-gate mtx
                  (emmu-escape-execute-session! ec fb esc sid dom)))
           (code (%alist-ref res 'status)))
      (if (%alist-ref res 'ok)
        (cons "200 OK"
              (http-json-encode
                (list->hash-table
                  `(("ok"                     . #t)
                    ("cache_engine"           . "emmu-cache")
                    ("emmu_cache_native_only" . 1)
                    ("admitted"               . ,(%alist-ref res 'admitted))
                    ("escape_velocity_met"    . ,(%alist-ref res 'escape-met))
                    ("effective_task_tok_s"   . ,(%alist-ref res 'eff-tok-s))
                    ("raw_emitted_tok_s"      . ,(%alist-ref res 'raw-tok-s))
                    ("ghost_hit"              . ,(%alist-ref res 'ghost-hit))
                    ("s32_pruned"             . ,(%alist-ref res 's32-pruned))
                    ("prefill_saved_bps"      . ,(%alist-ref res 'prefill-saved-bps))
                    ("ctrl_us"                . ,(%alist-ref res 'ctrl-us))))))
        (cons (if (= code 403) "403 Forbidden" "400 Bad Request")
              (http-json-encode
                (list->hash-table
                  `(("ok" . #f) ("error" . ,(%alist-ref res 'error)))))))))
   ((http-rl-match? rl "POST" "/v1/8d/emmu/firewall-drill")
    (let* ((res (with-completion-fifo-gate mtx
                  (emmu-escape-firewall-drill! ec fb esc sid dom)))
           (code (%alist-ref res 'status)))
      (if (%alist-ref res 'ok)
        (cons "200 OK"
              (http-json-encode
                (list->hash-table
                  `(("ok"                     . #t)
                    ("cache_engine"           . "emmu-cache")
                    ("emmu_cache_native_only" . 1)
                    ("quarantined_tripped"    . ,(%alist-ref res 'quarantined-tripped))
                    ("q_eff_fast"             . ,(%alist-ref res 'q-eff-fast))
                    ("q_plane_b"              . ,(%alist-ref res 'q-plane-b))
                    ("reset_ok"               . ,(%alist-ref res 'reset-ok))
                    ("recovered_fast"         . ,(%alist-ref res 'recovered-fast))
                    ("recovered_escape"       . ,(%alist-ref res 'recovered-escape))))))
        (cons (if (= code 403) "403 Forbidden" "500 Internal Server Error")
              (http-json-encode
                (list->hash-table
                  '(("ok" . #f) ("error" . "firewall_drill_failed"))))))))
   ((http-rl-match? rl "POST" "/v1/8d/emmu/bitplane-upgrade")
    (let* ((res (with-completion-fifo-gate mtx
                  (emmu-escape-bitplane-upgrade! ec esc sid dom)))
           (code (%alist-ref res 'status)))
      (if (%alist-ref res 'ok)
        (cons "200 OK"
              (http-json-encode
                (list->hash-table
                  `(("ok"                     . #t)
                    ("cache_engine"           . "emmu-cache")
                    ("emmu_cache_native_only" . 1)
                    ("plane0_recompute_ops"   . ,(%alist-ref res 'plane0-recompute-ops))
                    ("upgraded_parity_ppm"    . ,(%alist-ref res 'upgraded-parity-ppm))
                    ("anon_slab_bytes"        . ,(%alist-ref res 'anon-slab-bytes))
                    ("dirty_slots"            . ,(%alist-ref res 'dirty-slots))))))
        (cons (if (= code 403) "403 Forbidden" "500 Internal Server Error")
              (http-json-encode
                (list->hash-table
                  '(("ok" . #f) ("error" . "bitplane_upgrade_failed"))))))))
   (else #f)))

(def (mesh-emmu-escape-contract-admitted?
      native-only planes-disj esc-adm esc-met esc-eff esc-gh esc-prun esc-pbps
      fw-qt fw-qf fw-qpb fw-rst fw-rf fw-re
      bp-rec bp-ppm bp-anon
      distinct-models reloads peak-phys peak-mtl darwin-hr)
  (let ((v (u32vector native-only planes-disj esc-adm esc-met esc-eff esc-gh esc-prun esc-pbps
                      fw-qt fw-qf fw-qpb fw-rst fw-rf fw-re
                      bp-rec bp-ppm bp-anon
                      distinct-models reloads peak-phys peak-mtl darwin-hr)))
    (= (c-kont-idwr-emmu-escape-firewall-bitplane-admitted v) 1)))
