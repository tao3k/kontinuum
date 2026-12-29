;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-based verification for the five converged pure-runtime EMMU-KV Yuanxu Features:
;;;   1. `(emmu-kv +dag-sealing)`
;;;   2. `(emmu-kv +ascent-governance)`
;;;   3. `(emmu-kv +wire-frame-codec)`
;;;   4. `(emmu-kv +plas-epistemic-wavefront)`
;;;   5. `(emmu-kv +endogenous-self-gate)`

(import :std/test
        (only-in :clan/poo/object .o .@)
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/types
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/interface dag.)
        :tao3k/kontinuum/runtime/emmu-kv/features/ascent-governance/types
        :tao3k/kontinuum/runtime/emmu-kv/features/ascent-governance/cluster
        :tao3k/kontinuum/runtime/emmu-kv/features/ascent-governance/tenant-health
        :tao3k/kontinuum/runtime/emmu-kv/features/ascent-governance/traffic
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/ascent-governance/interface asc.)
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/types
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/codec
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/interface wfc.)
        :tao3k/kontinuum/runtime/emmu-kv/features/plas-epistemic-wavefront/types
        :tao3k/kontinuum/runtime/emmu-kv/features/plas-epistemic-wavefront/actor
        :tao3k/kontinuum/runtime/emmu-kv/features/plas-epistemic-wavefront/wavefront
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/plas-epistemic-wavefront/interface plas.)
        :tao3k/kontinuum/runtime/emmu-kv/features/endogenous-self-gate/types
        :tao3k/kontinuum/runtime/emmu-kv/features/endogenous-self-gate/controller
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/endogenous-self-gate/interface esg.))

(export emmu-kv-dag-ascent-wire-plas-selfgate-features-pbt-test)

(def emmu-kv-dag-ascent-wire-plas-selfgate-features-pbt-test
  (test-suite "Converged dag-sealing, ascent-governance, wire-frame-codec, plas-epistemic-wavefront and endogenous-self-gate Yuanxu Features"

    (test-case "zero server forwarding shims remain for all twelve deleted server modules"
      (for-each
        (lambda (p) (check (file-exists? p) => #f))
        '("server/http-plane/features/microkernel-gateway/dag-sealing.ss"
          "server/http-plane/features/cluster-gateway/ascent-cluster-governance.ss"
          "server/http-plane/features/cluster-gateway/ascent-tenant-health-governance.ss"
          "server/http-plane/features/cluster-gateway/ascent-traffic-governance.ss"
          "server/actor-protocol/wire-frame-codec.ss"
          "server/actor-protocol/fast-rpc-wire.ss"
          "server/actor-protocol/fast-rpc-encode.ss"
          "server/actor-protocol/fast-rpc-decode.ss"
          "server/actor-protocol/fast-rpc-codec.ss"
          "server/http-plane/features/cluster-gateway/plas-wavefront-actor.ss"
          "server/http-plane/features/cluster-gateway/plas-epistemic-wavefront.ss"
          "server/http-plane/features/cluster-gateway/mesh-runtime.ss")))

    (test-case "(emmu-kv +dag-sealing) interface: deterministic canonical JSON, cut seal, diamond dedup & LCA"
      (let* ((refined ((.@ dag.Feature refine) (.o)))
             (slot    (.@ refined dag-sealing))
             (iface   (.@ slot dag-sealing-iface)))
        (check (DagSealingIface? iface) => #t)
        (let ((ht1 (hash ("b" 2) ("a" 1)))
              (ht2 (hash ("a" 1) ("b" 2))))
          (check (DagSealingIface-canonical-json iface ht1)
                 => (DagSealingIface-canonical-json iface ht2)))
        (let* ((s1 (DagSealingIface-compute-timeline-cut-seal
                     iface "sess-1" 1 128 "model-a" 7 "q4" "pol-0" 42 "genesis"))
               (ent (hash ("session_id" "sess-1")
                          ("turn_idx" 1)
                          ("cursor_tok" 128)
                          ("model_spec" "model-a")
                          ("domain_tag" 7)
                          ("kv_tier" "q4")
                          ("policy_seal" "pol-0")
                          ("idwr_cut_seal" 42)
                          ("prev_cut_seal" "genesis")
                          ("cut_fnv64_seal" s1))))
          (check (string-length s1) => 16)
          (check (DagSealingIface-verify-timeline-cut-entry iface ent "genesis") => #t)
          (check (DagSealingIface-verify-chain-oldest-first iface (list ent)) => #t)
          (let ((b1 (hash ("bundle_id" "lora-a") ("content_fnv64" "aaaa") ("total_norm_bps" 120)))
                (b2 (hash ("bundle_id" "lora-b") ("content_fnv64" "bbbb") ("total_norm_bps" 80))))
            (let-values (((ok merged dedups tnorm)
                          (DagSealingIface-dedupe-merge-bundle-seals iface (list b1) (list b1 b2))))
              (check ok => #t)
              (check (length merged) => 2)
              (check dedups => 1)
              (check tnorm => 200)))
          (let ((ent-alt (hash ("cut_fnv64_seal" "different"))))
            (check (DagSealingIface-compute-lca-turn iface (list ent ent-alt) (list ent)) => 1)))))

    (test-case "(emmu-kv +ascent-governance) interface: stratified Datalog drain, snapshot, RBAC & traffic oracles"
      (let* ((refined ((.@ asc.Feature refine) (.o)))
             (slot    (.@ refined ascent-governance))
             (iface   (.@ slot ascent-governance-iface)))
        (check (AscentGovernanceIface? iface) => #t)
        (check (AscentGovernanceIface-safe-fs-path? iface "/tmp/cluster-state.json") => #t)
        (check (AscentGovernanceIface-safe-fs-path? iface "../etc/passwd") => #f)
        (check (AscentGovernanceIface-safe-target-string? iface "model-canary-a") => #t)
        (check (AscentGovernanceIface-safe-target-string? iface "bad target\n") => #f)
        (let ((drain-blocked
               (AscentGovernanceIface-verify-cluster-rollout-drain-kw
                 iface
                 (list backends: '(0)
                       healthy: '(0)
                       draining: '()
                       drained: '()
                       sleeping: '()
                       quarantined: '()
                       drain-target: 0))))
          (check (pair? drain-blocked) => #t)
          (check (cdr (assq 'drain-admitted drain-blocked)) => #f)
          (check (cdr (assq 'drain-last-healthy-blocked drain-blocked)) => #t))
        (let ((drain-ok
               (AscentGovernanceIface-verify-cluster-rollout-drain-kw
                 iface
                 (list backends: '(0 1)
                       healthy: '(0 1)
                       draining: '()
                       drained: '()
                       sleeping: '()
                       quarantined: '()
                       drain-target: 0))))
          (check (cdr (assq 'drain-admitted drain-ok)) => #t))
        (let ((adm
               (AscentGovernanceIface-verify-traffic-admission
                 iface 1 #t 4 32 100 20 10 #t)))
          (check (pair? adm) => #t)
          (check (cdr (assq 'admitted adm)) => #t))))

    (test-case "(emmu-kv +wire-frame-codec) interface: requires slab-buffer-pool, value & fast-RPC health roundtrip"
      (check (.@ wfc.Feature requires) => '(emmu-kv/slab-buffer-pool))
      (let* ((refined ((.@ wfc.Feature refine) (.o)))
             (slot    (.@ refined wire-frame-codec))
             (iface   (.@ slot wire-frame-codec-iface)))
        (check (WireFrameCodecIface? iface) => #t)
        (check (> (WireFrameCodecIface-max-frame-bytes iface) 0) => #t)
        (let* ((sample '(ok ("k" . 42) #(1 2 3)))
               (enc (WireFrameCodecIface-encode-value iface sample))
               (dec (WireFrameCodecIface-decode-value iface enc)))
          (check dec => sample))
        (let* ((framed (WireFrameCodecIface-encode-health iface "mesh-peer" 19 +frpc-flag-req+))
               (buf    (cdr framed))
               (body-len (fx- (u8vector-length buf) 4)))
          (let-values (((aname msg) (WireFrameCodecIface-decode-body iface "peer-did-1" buf body-len 4)))
            (check aname => "mesh-peer")
            (check (fast-rpc-message? msg) => #t)
            (check (fast-rpc-opcode msg) => +frpc-op-health+)
            (check (fast-rpc-seqno msg) => 19)))))

    (test-case "(emmu-kv +plas-epistemic-wavefront) interface: O(0) GDN fork/delta/query/prune & wavefront actor"
      (let* ((refined ((.@ plas.Feature refine) (.o)))
             (slot    (.@ refined plas-epistemic-wavefront))
             (iface   (.@ slot plas-epistemic-wavefront-iface)))
        (check (PlasEpistemicWavefrontIface? iface) => #t)
        (let* ((eng   (PlasEpistemicWavefrontIface-make-engine iface 24 15 8 16 0.35))
               (root  (PlasEpistemicWavefrontIface-make-gdn-root iface 4 8 #f))
               (child (PlasEpistemicWavefrontIface-actor-fork! iface root 1))
               (k     (f32vector 1.0 0.0 0.0 0.0))
               (v     (f32vector 0.0 2.0 0.0 0.0))
               (q     (f32vector 1.0 0.0 0.0 0.0)))
          (check (not (not eng)) => #t)
          (PlasEpistemicWavefrontIface-gdn-delta-step! iface child 0.9 0.5 k v)
          (let ((out (PlasEpistemicWavefrontIface-gdn-query iface child q)))
            (check (f32vector? out) => #t)
            (check (f32vector-length out) => 4))
          (PlasEpistemicWavefrontIface-gdn-prune! iface child))
        (let ((act (PlasEpistemicWavefrontIface-spawn-wavefront-actor! iface)))
          (check (plas-wavefront-actor? act) => #t)
          (let ((sk (make-expert-sketch)))
            (expert-sketch-set! sk 3)
            (check (PlasEpistemicWavefrontIface-actor-submit! iface act 101 0.85 sk) => #t)
            (let ((plan (PlasEpistemicWavefrontIface-actor-flush-waves! iface act 8)))
              (check (pair? plan) => #t))
            (PlasEpistemicWavefrontIface-actor-stop! iface act)
            (check (plas-wavefront-actor-closed? act) => #t)))))

    (test-case "(emmu-kv +endogenous-self-gate) interface: in-subspace vs orthogonal escape gating"
      (let* ((refined ((.@ esg.Feature refine) (.o)))
             (slot    (.@ refined endogenous-self-gate))
             (iface   (.@ slot endogenous-self-gate-iface)))
        (check (EndogenousSelfGateIface? iface) => #t)
        (let* ((sb   (.o vr-f32:     (f32vector 1.0 0.0 0.0 0.0
                                                0.0 1.0 0.0 0.0)
                         rank-r:     2
                         hidden-dim: 4))
               (x-in (f32vector 1.0 0.0 0.0 0.0
                                0.0 0.0 1.0 0.0))
               (rw   (f32vector 0.9 0.1
                                0.5 0.5))
               (res  (EndogenousSelfGateIface-self-gate! iface sb x-in rw 2 2)))
          (check (.@ res nan-inf) => 0)
          (check (.@ res n-clean-passed) => 1)
          (check (.@ res n-dirty-flagged) => 1)
          (check (.@ res dirty-mask-u32) => 2))))))
