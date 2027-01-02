;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Cold Property-Based & Adversarial Verification Suite for
;;; `Server.HttpPlane` `weave-spacetime-cartridge-ingress` (`REQ-EDVM-42`, `< 400 LOC`).

(import :std/test
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/edvm/canonical-cut-migration
        :tao3k/kontinuum/runtime/edvm/oestm-single-flight
        :tao3k/kontinuum/runtime/edvm/sgpt-plasticity
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/federation
        :tao3k/kontinuum/router/weave-fabric/types
        :tao3k/kontinuum/router/weave-handoff/types
        :tao3k/kontinuum/router/spacetime-cartridge-governor/objects
        :tao3k/kontinuum/server/http-plane/jepa-cluster-ingress)

(export weave-spacetime-cartridge-http-pbt-test)

(def (%mk-worker wid ten dom arch mep)
  (make-weave-worker-node
    wid ten dom arch mep '() '() (vector '(0 1)) (make-u64vector 4 0) 1 4 #t))

(def (%mk-wire-steps n goal-at refute-at)
  (let lp ((i 0) (acc '()))
    (if (fx>= i n)
      (reverse acc)
      (let ((h (make-hash-table)))
        (hash-put! h "tok" (fx+ 5 (fxmodulo i 29)))
        (hash-put! h "piece"
          (cond ((fx= i 0) "<think> ")
                ((fx= i refute-at) "bad_hypothesis(a, b).")
                ((fx= i goal-at) "fact(order, paid, bob).")
                (else " step")))
        (hash-put! h "refute_branch" (fx= i refute-at))
        (lp (fx+ i 1) (cons h acc))))))

(def weave-spacetime-cartridge-http-pbt-test
  (test-suite "Server.HttpPlane WEAVE Spacetime Thinking & Bucket-1 E_univ Cartridge Self-Accel Ingress PBT"

    (test-case "HTTP weave_spacetime_think: 0-GPU probe, exact-lossless firewall, Ascent early close, 0-ULP CoT KV isolation & spine sub-depth"
      (dock-blind-interconnect-port-capability!)
      (reset-http-weave-spacetime-cartridge-metrics!)
      (let* ((nl 4) (hdim 16) (vsz 96)
             (m (model-create-hybrid-ssm nl hdim 2 1 0 2 4 4 3 "SGSG" 4 2 24 0 vsz 4 20262901))
             (akv (emmu-arena-create 192 (max 1024 (model-kv-block-bytes m))))
             (rspec (hash ("known_facts" '())
                          ("implications" '(("paid" "shippable")))
                          ("goals" '(("order" "shippable" "bob")))))
             (steps (%mk-wire-steps 48 31 5)))
        ;; Calibrate low-entropy semantic axis on `m` so confident sub-depth gate engages cleanly:
        (let ((lmh (model-prop m 'lm-head))
              (rmf (model-prop m 'rms-final)))
          (let clp ((i 0))
            (when (fx< i (f32vector-length lmh))
              (f32vector-set! lmh i 0.0)
              (clp (fx+ i 1))))
          (let dlp ((d 0))
            (when (fx< d hdim)
              (f32vector-set! rmf d 4.0)
              (dlp (fx+ d 1))))
          (let* ((ps (emmu-seq-create akv 8))
                 (hp (make-f32vector hdim 0.0)))
            (forward-row-step! m ps 0 23 #f #f 0 2 #f hp)
            (emmu-seq-release-all! ps)
            (let dlp ((d 0))
              (when (fx< d hdim)
                (let ((sgn (if (>= (f32vector-ref hp d) 0.0) 18.0 -18.0)))
                  (f32vector-set! lmh d sgn)
                  (f32vector-set! lmh (fx+ hdim d) (- sgn)))
                (dlp (fx+ d 1))))))
        ;; 1. Refuted premise 0-GPU probe & short-circuit
        (let ((req-ref (hash ("session_id" "http-st-ref")
                             ("weave_spacetime_think" (hash ("premise_refuted" #t))))))
          (check (jepa-cluster-ingress-request-enabled? req-ref) => #t)
          (check (probe-http-jepa-cluster-zero-gpu-ready? req-ref) => #t)
          (let-values (((_t fin wakes _p _s meta) (execute-http-jepa-cluster-ingress! req-ref)))
            (check fin => "premise_refuted_short_circuit")
            (check wakes => 0)
            (check (hash-ref meta "premise_short_circuited") => #t)))
        ;; 2. Exact-lossless vs Certified-shortcircuit over live HTTP ingress
        (let ((seq-ll (emmu-seq-create akv 24))
              (seq-cs (emmu-seq-create akv 24))
              (mf-ll  (create-edvm-seq-manifold 64 nl))
              (mf-cs  (create-edvm-seq-manifold 64 nl)))
          (try
            (attach-edvm-manifold! seq-ll mf-ll)
            (attach-edvm-manifold! seq-cs mf-cs)
            (let ((req-ll (hash ("session_id" "http-st-ll")
                                ("weave_spacetime_think"
                                 (hash ("thinking_mode" "exact-lossless")
                                       ("reasoning_spec" rspec)
                                       ("think_steps" steps)
                                       ("prompt_token" 3) ("answer_token" 19) ("followup_token" 23)
                                       ("min_think_budget" 32) ("max_think_budget" 128)
                                       ("subdepth_exit_layer" 2)))))
                  (req-cs (hash ("session_id" "http-st-cs")
                                ("weave_spacetime_think"
                                 (hash ("thinking_mode" "certified-shortcircuit")
                                       ("reasoning_spec" rspec)
                                       ("think_steps" steps)
                                       ("prompt_token" 3) ("answer_token" 19) ("followup_token" 23)
                                       ("min_think_budget" 32) ("max_think_budget" 128)
                                       ("subdepth_exit_layer" 2) ("effective_batch_m" 2))))))
              (let-values (((_tl fin-l _wl _pl _sl meta-l)
                            (execute-http-jepa-cluster-ingress! req-ll model: m base-seq: seq-ll base-pos: 0))
                           ((_tc fin-c _wc _pc saved-c meta-c)
                            (execute-http-jepa-cluster-ingress! req-cs model: m base-seq: seq-cs base-pos: 0)))
                (check fin-l => "stop")
                (check (hash-ref meta-l "exact_lossless_firewall") => #t)
                (check (hash-ref meta-l "think_tokens_emitted") => 48)
                (check (hash-ref meta-l "think_kv_retracted") => #f)
                (check (hash-ref meta-l "subdepth_admitted") => #f)
                (check fin-c => "stop")
                (check (hash-ref meta-c "exact_lossless_firewall") => #f)
                (check (hash-ref meta-c "think_tokens_emitted") => 32)
                (check (hash-ref meta-c "think_close_reason") => "ascent-goal-certified")
                (check (hash-ref meta-c "dead_branches_tombstoned") => 1)
                (check (hash-ref meta-c "think_kv_retracted") => #t)
                (check (hash-ref meta-c "coordinates_locked") => #t)
                (check (hash-ref meta-c "kv_pos_after") => (hash-ref meta-c "gdn_steps_after"))
                (check (hash-ref meta-c "kv_pos_after") => (hash-ref meta-c "rope_pos_after"))
                (check (hash-ref meta-c "subdepth_admitted") => #t)
                (check (> (hash-ref meta-c "moe_bytes_saved") 0) => #t)
                (check (hash-ref meta-c "kernel_wave_channel") => "asymmetric-vector-or-amx")
                (check (> (hash-ref meta-c "shannon_spacetime_gain") 3.5) => #t)
                (check (> saved-c 0) => #t)))
            (finally
              (emmu-seq-release-all! seq-ll)
              (emmu-seq-release-all! seq-cs)
              (emmu-arena-destroy! akv))))))

    (test-case "HTTP weave_cartridge_self_accel: Turn 1->2->3 0-Wave L0 staircase, heterogeneous GqaMoe/MlaMoe E_univ graduation, taint/tenant firewalls & eviction tombstone + DRed instant revocation"
      (dock-blind-interconnect-port-capability!)
      (def cap (make-native-leanpoo-proof-kernel-capability))
      (with-formal-proof-kernel-capability cap
        (lambda ()
          (let* ((m-ssm (model-create-hybrid-ssm 4 16 2 1 0 2 4 4 3 "SGSG" 4 2 24 0 96 4 20262911))
                 (m-gqa (model-create-gqa-moe 2 24 3 1 1 4 2 24 8 128 4 20262912))
                 (m-mla (model-create-mla-moe 2 32 4 8 8 4 4 2 32 8 160 4 20262913))
                 (ar-s  (emmu-arena-create 64 (max 1024 (model-kv-block-bytes m-ssm))))
                 (ar-g  (emmu-arena-create 32 (max 1024 (model-kv-block-bytes m-gqa))))
                 (ar-m  (emmu-arena-create 32 (max 1024 (model-kv-block-bytes m-mla))))
                 (sq-s  (emmu-seq-create ar-s 16))
                 (_mfs  (attach-edvm-manifold! sq-s (create-edvm-seq-manifold 32 4)))
                 (mf-g  (create-edvm-seq-manifold 32 2))
                 (mf-m  (create-edvm-seq-manifold 32 2))
                 (sg-g  (sgpt-plasticity-runtime-create 24 4))
                 (sg-m  (sgpt-plasticity-runtime-create 32 4))
                 (obank (oestm-bank-create 8 4))
                 (tx-f  (epistemic-federation-runtime-create #x5111 101 96 #x55aa))
                 (rx-g  (epistemic-federation-runtime-create #x5222 202 128 #x55aa sgpt-runtime: sg-g))
                 (rx-m  (epistemic-federation-runtime-create #x5333 303 160 #x55aa sgpt-runtime: sg-m))
                 (ep-g  (make-weave-peer-handoff-endpoint
                          (%mk-worker 'peer-gqa "tenant-alpha" 77 'dense-gqa-moe 1)
                          ar-g (emuu-canonical-pool-create) rx-g m-gqa sg-g mf-g))
                 (ep-m  (make-weave-peer-handoff-endpoint
                          (%mk-worker 'peer-mla "tenant-alpha" 77 'mla-latent-moe 1)
                          ar-m (emuu-canonical-pool-create) rx-m m-mla sg-m mf-m))
                 (eps   (list ep-g ep-m))
                 (hub   (create-router-cartridge-governor-hub confirm-turns: 2 tau-cert-mnats: 105))
                 (reg   (create-http-jepa-cluster-session-registry max-sessions: 8 idle-ttl-ms: 1000))
                 (sid   "http-cart-sess-1")
                 (lanes '(1 -1 1 -1 1 -1 1 -1)))
            (try
              ;; 1. Cross-tenant & tainted-ancestors firewalls over HTTP
              (let ((req-bad-t (hash ("session_id" sid)
                                     ("weave_cartridge_self_accel"
                                      (hash ("tenant_id" "tenant-intruder") ("domain_u64" 77)
                                            ("expected_tenant_id" "tenant-alpha") ("expected_domain_u64" 77)
                                            ("route_key" "lemma_http") ("fwht_lanes" lanes)))))
                    (req-taint (hash ("session_id" sid)
                                     ("weave_cartridge_self_accel"
                                      (hash ("tenant_id" "tenant-alpha") ("domain_u64" 77)
                                            ("route_key" "lemma_tainted") ("fwht_lanes" lanes)
                                            ("tainted_ancestors" #t))))))
                (let-values (((_t1 fin1 _w1 _p1 _s1 m1)
                              (execute-http-jepa-cluster-ingress!
                                req-bad-t model: m-ssm base-seq: sq-s base-pos: 0
                                cartridge-hub: hub cluster-registry: reg))
                             ((_t2 _fin2 _w2 _p2 _s2 m2)
                              (execute-http-jepa-cluster-ingress!
                                req-taint model: m-ssm base-seq: sq-s base-pos: 0
                                cartridge-hub: hub cluster-registry: reg)))
                  (check fin1 => "cartridge_cross_tenant_rejected")
                  (check (hash-ref m1 "admitted") => #f)
                  (check (hash-ref m2 "taint_blocked") => #t)
                  (check (hash-ref m2 "crystallized_now") => #f)))
              ;; 2. Turn 1 explore -> Turn 2 confirm & Bucket-1 E_univ graduation to GqaMoe & MlaMoe -> Turn 3 0-Wave L0!
              (let ((mk-step (lambda (target-peer slot-i)
                               (hash ("session_id" sid)
                                     ("weave_cartridge_self_accel"
                                      (hash ("tenant_id" "tenant-alpha") ("domain_u64" 77)
                                            ("route_key" "lemma_http") ("fwht_lanes" lanes)
                                            ("premise_clause" 2) ("query_token" 9)
                                            ("target_peer_id" target-peer) ("slot_idx" slot-i)))))))
                (let-values (((_o1 _f1 w1 p1 _sv1 m1)
                              (execute-http-jepa-cluster-ingress!
                                (mk-step "peer-gqa" 1) model: m-ssm base-seq: sq-s base-pos: 1
                                peer-endpoints: eps tx-federation-rt: tx-f
                                cartridge-hub: hub cluster-registry: reg))
                             ((_o2 _f2 w2 p2 _sv2 m2)
                              (execute-http-jepa-cluster-ingress!
                                (mk-step "peer-gqa" 2) model: m-ssm base-seq: sq-s base-pos: 2
                                peer-endpoints: eps tx-federation-rt: tx-f
                                cartridge-hub: hub cluster-registry: reg))
                             ((_o3 f3 w3 p3 _sv3 m3)
                              (execute-http-jepa-cluster-ingress!
                                (mk-step "peer-gqa" 3) model: m-ssm base-seq: sq-s base-pos: 3
                                peer-endpoints: eps tx-federation-rt: tx-f
                                cartridge-hub: hub cluster-registry: reg)))
                  (check (> w1 0) => #t)
                  (check (> w2 0) => #t)
                  (check (hash-ref m2 "crystallized_now") => #t)
                  (check (hash-ref m2 "cross_arch_e_iso_blocked") => #t)
                  (check (hash-ref m2 "heterogeneous_e_univ_mounted") => #t)
                  (check f3 => "zero_wave_l0_crystal")
                  (check w3 => 0)
                  (check (hash-ref m3 "zero_wave_l0") => #t)
                  (check (> p1 p2) => #t)
                  (check (> p2 p3) => #t)
                  (check (> (hash-ref m3 "turn_shannon_gain") 100.0) => #t))
                ;; Serve heterogeneous GqaMoe peer L0 over HTTP at 0 GPU waves!
                (let ((req-peer (hash ("session_id" sid)
                                      ("weave_cartridge_self_accel"
                                       (hash ("action" "serve_peer_l0")
                                             ("tenant_id" "tenant-alpha") ("domain_u64" 77)
                                             ("target_peer_id" "peer-gqa")
                                             ("route_key" "lemma_http") ("fwht_lanes" lanes)
                                             ("query_token" 9))))))
                  (check (probe-http-jepa-cluster-zero-gpu-ready? req-peer cluster-registry: reg) => #t)
                  (let-values (((_op fp wp _pp _sp mp)
                                (execute-http-jepa-cluster-ingress!
                                  req-peer peer-endpoints: eps
                                  cartridge-hub: hub cluster-registry: reg)))
                    (check fp => "zero_wave_l0_crystal")
                    (check wp => 0)
                    (check (hash-ref mp "zero_wave_l0") => #t))))
              ;; 3. DRed retract + session eviction write-ahead tombstone fence -> 0 stale L0 hits on reopen!
              (let ((req-ret (hash ("session_id" sid)
                                   ("weave_cartridge_self_accel"
                                    (hash ("action" "dred_retract")
                                          ("tenant_id" "tenant-alpha") ("domain_u64" 77)
                                          ("target_peer_id" "peer-gqa") ("premise_clause" 2))))))
                (let-values (((_or fr wr _pr _sr mr)
                              (execute-http-jepa-cluster-ingress!
                                req-ret peer-endpoints: eps oestm-runtime: obank
                                cartridge-hub: hub cluster-registry: reg)))
                  (check fr => "dred_retracted")
                  (check wr => 0)
                  (check (> (hash-ref mr "effective_dred_epoch") 0) => #t)
                  (check (hash-ref mr "stale_l0_hits") => 0)))
              ;; Evict session so only write-ahead tombstone survives, then query fresh hub + reopened session!
              (evict-http-jepa-cluster-sessions! reg now-ms: (fx+ (jepa-cluster-now-ms) 10000))
              (check (http-jepa-cluster-active-session-count reg) => 0)
              (let* ((fresh-hub (create-router-cartridge-governor-hub confirm-turns: 1 tau-cert-mnats: 105))
                     ;; Seed crystal at epoch 0 on `fresh-hub`, then reopen session `sid` whose tombstone is at epoch >= 1!
                     (_seed     (router-step-weave-cartridge-self-accel!
                                  fresh-hub m-ssm sq-s 4 9
                                  weave-tenant-id: "tenant-alpha" weave-domain-u64: 77
                                  route-key: 'lemma_http fwht-lanes: '#(1 -1 1 -1 1 -1 1 -1)
                                  premise-clause: 2 ascent-certified?: #t))
                     (req-reop  (hash ("session_id" sid)
                                      ("weave_cartridge_self_accel"
                                       (hash ("tenant_id" "tenant-alpha") ("domain_u64" 77)
                                             ("route_key" "lemma_http") ("fwht_lanes" lanes)
                                             ("premise_clause" 2) ("query_token" 9))))))
                (let-values (((_ore fre wre _pre _sre mre)
                              (execute-http-jepa-cluster-ingress!
                                req-reop model: m-ssm base-seq: sq-s base-pos: 5
                                cartridge-hub: fresh-hub cluster-registry: reg)))
                  ;; Write-ahead tombstone immediately de-crystallized the stale epoch-0 crystal (`zero_wave_l0 == #f`)!
                  (check (hash-ref mre "zero_wave_l0") => #f)
                  (check (> wre 0) => #t)
                  (check (> (hash-ref mre "effective_dred_epoch") 0) => #t)
                  (check (hash-ref mre "stale_l0_hits") => 0)
                  (check (hash-ref mre "tombstone_resurrection_leaks") => 0)
                  (check fre => "stop")))
              (finally
                (epistemic-federation-runtime-close! tx-f)
                (epistemic-federation-runtime-close! rx-g)
                (epistemic-federation-runtime-close! rx-m)
                (emmu-seq-release-all! sq-s)
                (emmu-arena-destroy! ar-s)
                (emmu-arena-destroy! ar-g)
                (emmu-arena-destroy! ar-m)))))))))
