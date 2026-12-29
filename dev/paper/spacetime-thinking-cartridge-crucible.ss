;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live `Router.spacetime-cartridge-governor` (`exact-lossless` Firewall,
;;; Coordinate-Pinned `gdnRoMode = 1` Bellman Latent Spacetime, `0-ULP` Ephemeral
;;; `<think>` KV Retraction & Conformal-Gated Spine-Preserving MoE Sub-Depth, `REQ-EDVM-41`)
;;; and `Server.HttpPlane` Live `WEAVE` `Bucket-1` `64B` MAC `E_univ` Zero-Wave Cartridge
;;; Self-Acceleration with Write-Ahead Tombstone / `DRed` Instant De-Crystallization
;;; (`REQ-EDVM-42`) Paper Crucible (`< 400 LOC`).

(import (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element? validate)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/shannon-channel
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
        :tao3k/kontinuum/router/spacetime-cartridge-governor/types
        :tao3k/kontinuum/router/spacetime-cartridge-governor/objects
        :tao3k/kontinuum/router/spacetime-cartridge-governor/interface
        :tao3k/kontinuum/server/http-plane/jepa-cluster-ingress)

(export run-live-spacetime-thinking-and-cartridge-crucible)

(declare (block) (standard-bindings) (extended-bindings))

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
                ((fx= i goal-at) "fact(claim, audited, root).")
                (else " step")))
        (hash-put! h "refute_branch" (fx= i refute-at))
        (lp (fx+ i 1) (cons h acc))))))

(def (run-live-spacetime-thinking-and-cartridge-crucible)
  (dock-blind-interconnect-port-capability!)
  (let* ((obl5    (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000)))
         (exports (.@ (.@ SpacetimeCartridgeGovernor core) exports))
         (scope?  (and (element? RouterSpacetimeCartridgeGovernorScopeType exports)
                       (eq? (.@ (validate RouterSpacetimeCartridgeGovernorScopeType exports)
                                RouterSpacetimeCartridgeGovernorProto.)
                            RouterSpacetimeCartridgeGovernorProto.)
                       (shannon-source-channel-contract-valid?
                         RouterSpacetimeCartridgeGovernorProto.)
                       (engine-contract-admissible?
                         RouterSpacetimeCartridgeGovernorProto. 'paper-scg)))
         (st-ok? #f) (st-gain 1.0)
         (cg-ok? #f) (cg-gain 1.0))
    ;; 1. `REQ-EDVM-41`: Live HTTP `weave_spacetime_think` (`exact-lossless` vs `certified-shortcircuit`)
    (let* ((nl 4) (hdim 16) (vsz 96)
           (m   (model-create-hybrid-ssm nl hdim 2 1 0 2 4 4 3 "SGSG" 4 2 24 0 vsz 4 20263101))
           (akv (emmu-arena-create 160 (max 1024 (model-kv-block-bytes m))))
           (rsp (hash ("known_facts" '())
                      ("implications" '(("audited" "approved")))
                      ("goals" '(("claim" "approved" "root")))))
           (steps (%mk-wire-steps 48 31 6)))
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
      (let ((sll (emmu-seq-create akv 24))
            (scs (emmu-seq-create akv 24)))
        (try
          (attach-edvm-manifold! sll (create-edvm-seq-manifold 64 nl))
          (attach-edvm-manifold! scs (create-edvm-seq-manifold 64 nl))
          (let ((rll (hash ("session_id" "paper-st-ll")
                           ("weave_spacetime_think"
                            (hash ("thinking_mode" "exact-lossless")
                                  ("reasoning_spec" rsp) ("think_steps" steps)
                                  ("min_think_budget" 32) ("max_think_budget" 128)
                                  ("subdepth_exit_layer" 2)))))
                (rcs (hash ("session_id" "paper-st-cs")
                           ("weave_spacetime_think"
                            (hash ("thinking_mode" "certified-shortcircuit")
                                  ("reasoning_spec" rsp) ("think_steps" steps)
                                  ("min_think_budget" 32) ("max_think_budget" 128)
                                  ("subdepth_exit_layer" 2) ("effective_batch_m" 2))))))
            (let-values (((_tl fl _wl _pl _sl ml)
                          (execute-http-jepa-cluster-ingress! rll model: m base-seq: sll base-pos: 0))
                         ((_tc fc _wc _pc svc mc)
                          (execute-http-jepa-cluster-ingress! rcs model: m base-seq: scs base-pos: 0))
                         ((rec-ok? rp rc)
                          (router-recertify-spacetime-cartridge-governor-policy! obl5 32 105)))
              (set! st-gain (hash-ref mc "shannon_spacetime_gain"))
              (set! st-ok?
                (and scope? rec-ok? (fx= rp #b00001) (fx= rc #b11111)
                     (string=? fl "stop") (string=? fc "stop")
                     (eq? (hash-ref ml "exact_lossless_firewall") #t)
                     (fx= (hash-ref ml "think_tokens_emitted") 48)
                     (eq? (hash-ref ml "subdepth_admitted") #f)
                     (fx= (hash-ref mc "think_tokens_emitted") 32)
                     (string=? (hash-ref mc "think_close_reason") "ascent-goal-certified")
                     (fx= (hash-ref mc "dead_branches_tombstoned") 1)
                     (eq? (hash-ref mc "think_kv_retracted") #t)
                     (eq? (hash-ref mc "coordinates_locked") #t)
                     (fx= (hash-ref mc "kv_pos_after") (hash-ref mc "gdn_steps_after"))
                     (fx= (hash-ref mc "kv_pos_after") (hash-ref mc "rope_pos_after"))
                     (eq? (hash-ref mc "subdepth_admitted") #t)
                     (> (hash-ref mc "moe_bytes_saved") 0)
                     (> svc 0) (> st-gain 3.5)))))
          (finally
            (emmu-seq-release-all! sll)
            (emmu-seq-release-all! scs)
            (emmu-arena-destroy! akv)))))

    ;; 2. `REQ-EDVM-42`: Live HTTP `weave_cartridge_self_accel` (`Bucket-1` `E_univ` 0-Wave + Tombstone/DRed)
    (let* ((m-ssm (model-create-hybrid-ssm 4 16 2 1 0 2 4 4 3 "SGSG" 4 2 24 0 96 4 20263111))
           (m-gqa (model-create-gqa-moe 2 24 3 1 1 4 2 24 8 128 4 20263112))
           (ar-s  (emmu-arena-create 48 (max 1024 (model-kv-block-bytes m-ssm))))
           (ar-g  (emmu-arena-create 32 (max 1024 (model-kv-block-bytes m-gqa))))
           (sq-s  (emmu-seq-create ar-s 12))
           (_mfs  (attach-edvm-manifold! sq-s (create-edvm-seq-manifold 32 4)))
           (mf-g  (create-edvm-seq-manifold 32 2))
           (sg-g  (sgpt-plasticity-runtime-create 24 4))
           (obank (oestm-bank-create 8 4))
           (tx-f  (epistemic-federation-runtime-create #x6111 101 96 #x55aa))
           (rx-g  (epistemic-federation-runtime-create #x6222 202 128 #x55aa sgpt-runtime: sg-g))
           (ep-g  (make-weave-peer-handoff-endpoint
                    (%mk-worker 'paper-gqa-peer "tenant-paper" 91 'dense-gqa-moe 1)
                    ar-g (emuu-canonical-pool-create) rx-g m-gqa sg-g mf-g))
           (hub   (create-router-cartridge-governor-hub confirm-turns: 2 tau-cert-mnats: 105))
           (reg   (create-http-jepa-cluster-session-registry max-sessions: 4 idle-ttl-ms: 1000))
           (lanes '(1 -1 1 -1 1 -1 1 -1))
           (mk-st (lambda (si)
                    (hash ("session_id" "paper-cart-sess")
                          ("weave_cartridge_self_accel"
                           (hash ("tenant_id" "tenant-paper") ("domain_u64" 91)
                                 ("route_key" "paper_lemma") ("fwht_lanes" lanes)
                                 ("premise_clause" 2) ("query_token" 9)
                                 ("target_peer_id" "paper-gqa-peer") ("slot_idx" si)))))))
      (try
        (let-values (((_o1 _f1 _w1 p1 _s1 _m1)
                      (execute-http-jepa-cluster-ingress!
                        (mk-st 1) model: m-ssm base-seq: sq-s base-pos: 0
                        peer-endpoints: (list ep-g) tx-federation-rt: tx-f
                        cartridge-hub: hub cluster-registry: reg))
                     ((_o2 _f2 _w2 p2 _s2 m2)
                      (execute-http-jepa-cluster-ingress!
                        (mk-st 2) model: m-ssm base-seq: sq-s base-pos: 1
                        peer-endpoints: (list ep-g) tx-federation-rt: tx-f
                        cartridge-hub: hub cluster-registry: reg))
                     ((_o3 f3 w3 p3 _s3 m3)
                      (execute-http-jepa-cluster-ingress!
                        (mk-st 3) model: m-ssm base-seq: sq-s base-pos: 2
                        peer-endpoints: (list ep-g) tx-federation-rt: tx-f
                        cartridge-hub: hub cluster-registry: reg)))
          (let ((req-p (hash ("session_id" "paper-cart-sess")
                             ("weave_cartridge_self_accel"
                              (hash ("action" "serve_peer_l0")
                                    ("tenant_id" "tenant-paper") ("domain_u64" 91)
                                    ("target_peer_id" "paper-gqa-peer")
                                    ("route_key" "paper_lemma") ("fwht_lanes" lanes)))))
                (req-r (hash ("session_id" "paper-cart-sess")
                             ("weave_cartridge_self_accel"
                              (hash ("action" "dred_retract")
                                    ("tenant_id" "tenant-paper") ("domain_u64" 91)
                                    ("target_peer_id" "paper-gqa-peer") ("premise_clause" 2))))))
            (let-values (((_op fp wp _pp _sp _mp)
                          (execute-http-jepa-cluster-ingress!
                            req-p peer-endpoints: (list ep-g)
                            cartridge-hub: hub cluster-registry: reg))
                         ((_or fr wr _pr _sr mr)
                          (execute-http-jepa-cluster-ingress!
                            req-r peer-endpoints: (list ep-g) oestm-runtime: obank
                            cartridge-hub: hub cluster-registry: reg)))
              (let-values (((_op2 _fp2 _wp2 _pp2 _sp2 mp2)
                            (execute-http-jepa-cluster-ingress!
                              req-p peer-endpoints: (list ep-g)
                              cartridge-hub: hub cluster-registry: reg)))
                (set! cg-gain (hash-ref m3 "turn_shannon_gain"))
                (set! cg-ok?
                  (and (eq? (hash-ref m2 "cross_arch_e_iso_blocked") #t)
                       (eq? (hash-ref m2 "heterogeneous_e_univ_mounted") #t)
                       (string=? f3 "zero_wave_l0_crystal") (fx= w3 0)
                       (> p1 p2) (> p2 p3) (> cg-gain 100.0)
                       (string=? fp "zero_wave_l0_crystal") (fx= wp 0)
                       (string=? fr "dred_retracted") (fx= wr 0)
                       (fx= (hash-ref mr "stale_l0_hits") 0)
                       (eq? (hash-ref mp2 "zero_wave_l0") #f)))))))
        (finally
          (epistemic-federation-runtime-close! tx-f)
          (epistemic-federation-runtime-close! rx-g)
          (destroy-http-jepa-cluster-session-arenas! reg)
          (emmu-seq-release-all! sq-s)
          (emmu-arena-destroy! ar-s)
          (emmu-arena-destroy! ar-g))))
    (values st-ok? st-gain cg-ok? cg-gain)))
