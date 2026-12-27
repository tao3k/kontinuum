;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for Cross-Architecture Extensible Byzantine
;;; Epistemic Federation Over the `32 MiB` Universal Staging Ring:
;;;   1. `32 MiB` 4-bucket layout, `10-QP` TB5 ceiling, `2M < M(M-1)` scaling & router;
;;;   2. `64B` wire codec round-trip, keyed MAC tamper, replay fence & multi-hop risk;
;;;   3. Three-zone `Tier-C` adjudication (`0` honest false slash), staked Sybil gate &
;;;      open extensible envelope-sort registration (fail-closed on unknown sort,
;;;      dynamic admission once registered);
;;;   4. Live `32 MiB` staging ring `Tier-0` zero-GPU-wave mount into `L0` Morphism TLB
;;;      backed by live Lake-locked `LeanPoo` (`attestDigest` + `closePending`);
;;;   5. Lossy `UC` chaos deflection to IP-escape ring & `Bucket-3` Ping-Pong `SIGKILL`
;;;      hot-takeover (`< 16` tail tokens) + Yuanxu POO feature contract.

(import :std/test
        (only-in :clan/poo/object .o .ref)
        (only-in :clan/poo/type element?)
        (only-in :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
                 +interconnect-status-uc-dropped+
                 with-blind-interconnect-port-capability)
        (only-in :tao3k/kontinuum/runtime/substrate-bridge/blind-interconnect-adapter
                 make-native-blind-interconnect-port-capability
                 dock-blind-interconnect-port-capability!)
        (only-in :tao3k/kontinuum/runtime/substrate-bridge/blind-proof-kernel-adapter
                 install-native-leanpoo-proof-kernel-capability!)
        :tao3k/kontinuum/std/algorithms/epistemic-federation
        :tao3k/kontinuum/runtime/emmu-kv/features/sgpt-plasticity/objects
        :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-federation/types
        :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-federation/objects
        :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-federation/interface)

(export epistemic-federation-pbt-test)

(def (%lcg-next st)
  (bitwise-and (+ (* st 1103515245) 12345) #x3fffffff))

(def epistemic-federation-pbt-test
  (test-suite "Extensible Byzantine Epistemic Federation Over 32 MiB Staging Ring PBT"

    (test-case "1. 32 MiB 4-bucket alignment, 10-QP ceiling, 2M < M(M-1) scaling & cross-arch router"
      (check (fed-arena-slot-offset 0 0 284 0 #f) => +fed-bucket-zero-base+)
      (check (fed-arena-slot-offset 1 0 4096 9 #f) => +fed-bucket-one-base+)
      (check (fed-arena-slot-offset 2 7 65536 3 #f) => (+ +fed-bucket-two-base+ (* 7 1048576)))
      (check (fed-arena-slot-offset 3 0 4096 0 #f) => +fed-bucket-three-base+)
      (check (fed-arena-slot-offset 3 1 4096 0 #f) => (+ +fed-bucket-three-base+ 8388608))
      (check (fed-arena-slot-offset 0 0 4033 0 #f) => -1)
      (check (fed-arena-slot-offset 3 2 1024 0 #f) => -1)
      (check (fed-arena-slot-offset 0 0 284 10 #f) => -1)
      (check (fed-arena-slot-offset 0 0 284 10 #t) => +fed-bucket-zero-base+)
      (check (fed-hub-codec-scaling-dominates? 3) => #f)
      (let lp ((m 4))
        (when (<= m 64)
          (check (fed-hub-codec-scaling-dominates? m) => #t)
          (lp (+ m 1))))
      (let ((ssm-a  (make-fed-peer-identity 'ssm-a 'pure-ssm 1536 151936 #x1111 #x10 200))
            (moe-b  (make-fed-peer-identity 'moe-b 'hybrid-moe 4096 151936 #x2222 #x20 200))
            (gemma  (make-fed-peer-identity 'gemma 'hybrid-gqa 3840 262144 #x3333 #x30 200)))
        (check (fed-route-cross-arch-capsule ssm-a moe-b 284 40 105 #t) => 'bucket0-token-tree-graft)
        (check (fed-route-cross-arch-capsule ssm-a gemma 284 40 105 #t) => 'bucket1-canonical-ast-lemma)
        (check (fed-route-cross-arch-capsule ssm-a gemma 284 106 105 #t) => 'rejected-fail-closed)
        (check (fed-route-cross-arch-capsule ssm-a moe-b 284 40 105 #f) => 'rejected-fail-closed)))

    (test-case "2. 64B wire codec 100-trial round-trip, MAC tamper, replay fence & multi-hop risk conservation"
      (install-native-leanpoo-proof-kernel-capability!)
      (let* ((key #x123456789ABC)
             (buf (make-u8vector 65536 0))
             (fw  (fed-firewall-create #xAAAABBBBCCCC #x10203040 262144 key)))
        (let lp ((i 0) (st 77123))
          (when (< i 100)
            (let* ((st1  (%lcg-next st))
                   (plen (modulo st1 512))
                   (pl   (make-u8vector plen (modulo (+ i 17) 251)))
                   (hdr  (make-fed-envelope-hdr
                           +fed-env-magic+ +fed-abi-version+
                           +fed-sort-universal+ 1 +fed-kind-utf8-ast-lemma+ plen
                           #xAAAABBBBCCCC #x10203040 151936 (+ i 1) 35 #t #t 0 0 #b11))
                   (n    (fed-encode-envelope-into! buf 0 hdr pl 0 plen key))
                   (dec  (fed-decode-envelope-header buf 0 n key)))
              (check n => (+ 64 plen))
              (check (fed-envelope-hdr? dec) => #t)
              (check (fed-envelope-hdr-mac-valid? dec) => #t)
              (check (fed-envelope-hdr-payload-bytes dec) => plen)
              (check (fed-envelope-hdr-seq-generation dec) => (+ i 1))
              (lp (+ i 1) st1))))
        (let* ((pl   (string->utf8 "(lemma-proved (eq? (+ 2 2) 4))"))
               (plen (u8vector-length pl))
               (hdr  (make-fed-envelope-hdr
                       +fed-env-magic+ +fed-abi-version+
                       +fed-sort-universal+ 1 +fed-kind-utf8-ast-lemma+ plen
                       #x111122223333 #x99887766 151936 10 70 #t #t 0 0 #b1))
               (n    (fed-encode-envelope-into! buf 0 hdr pl 0 plen key)))
          (let ((v-launder (fed-firewall-admit-frame! fw 'peer-x buf 0 n 65 5 200 #t 0 80)))
            (check (fed-ingress-verdict-verdict v-launder) => 'reject-drop)
            (check (fed-ingress-verdict-mounted? v-launder) => #f)
            (check (fed-ingress-verdict-effective-risk v-launder) => 140))
          (let ((v-ok (fed-firewall-admit-frame! fw 'peer-x buf 0 n 20 5 200 #t 0 80)))
            (check (fed-ingress-verdict-verdict v-ok) => 'mount-tier0-zero-gpu)
            (check (fed-ingress-verdict-mounted? v-ok) => #t)
            (check (fed-ingress-verdict-gpu-waves v-ok) => 0)
            (check (fed-ingress-verdict-cert-mask v-ok) => +fed-full-obligation-mask+)
            (check (string? (fed-ingress-verdict-attested-digest v-ok)) => #t))
          (let ((v-rep (fed-firewall-admit-frame! fw 'peer-x buf 0 n 20 5 200 #t 0 80)))
            (check (fed-ingress-verdict-verdict v-rep) => 'reject-drop)
            (check (fed-ingress-verdict-mounted? v-rep) => #f))
          (let* ((hdr2 (make-fed-envelope-hdr
                         +fed-env-magic+ +fed-abi-version+
                         +fed-sort-universal+ 1 +fed-kind-utf8-ast-lemma+ plen
                         #x111122223333 #x99887766 151936 11 40 #t #t 0 0 #b1))
                 (n2   (fed-encode-envelope-into! buf 0 hdr2 pl 0 plen key)))
            (u8vector-set! buf (+ 64 2) (fxxor (u8vector-ref buf (+ 64 2)) #xFF))
            (let ((v-tamp (fed-firewall-admit-frame! fw 'peer-x buf 0 n2 10 5 200 #t 0 80)))
              (check (fed-ingress-verdict-verdict v-tamp) => 'reject-drop)
              (check (fed-ingress-verdict-mounted? v-tamp) => #f))))))

    (test-case "3. Three-zone Tier-C adjudication, staked Sybil & open extensible envelope-sort dispatch"
      (install-native-leanpoo-proof-kernel-capability!)
      (let* ((key #x55AA33CC1199)
             (buf (make-u8vector 8192 0))
             (fw  (fed-firewall-create #xAAAABBBBCCCC #x10203040 262144 key))
             (pl  (string->utf8 "(canonical-ast (goal-proved))"))
             (pl-len (u8vector-length pl)))
        ;; (a) Unstaked Sybil peer rejected fail-closed
        (let* ((h0 (make-fed-envelope-hdr
                     +fed-env-magic+ 1 +fed-sort-universal+ 1 +fed-kind-utf8-ast-lemma+ pl-len
                     #x1111 #x99 151936 1 30 #t #t 0 0 1))
               (n0 (fed-encode-envelope-into! buf 0 h0 pl 0 pl-len key))
               (v0 (fed-firewall-admit-frame! fw 'sybil buf 0 n0 10 0 0 #t 0 80)))
          (check (fed-ingress-verdict-verdict v0) => 'reject-drop))
        ;; (b) Cross-vocab raw token IDs rejected fail-closed
        (let* ((h1 (make-fed-envelope-hdr
                     +fed-env-magic+ 1 +fed-sort-universal+ 0 +fed-kind-raw-token-kv+ pl-len
                     #x1111 #x99 151936 2 30 #t #t 0 0 1))
               (n1 (fed-encode-envelope-into! buf 0 h1 pl 0 pl-len key))
               (v1 (fed-firewall-admit-frame! fw 'hetero buf 0 n1 10 0 200 #t 0 80)))
          (check (fed-ingress-verdict-verdict v1) => 'reject-drop))
        ;; (c) Cross-family E_iso rejected fail-closed
        (let* ((h2 (make-fed-envelope-hdr
                     +fed-env-magic+ 1 +fed-sort-isomorphic+ 2 +fed-kind-sigma-cut+ pl-len
                     #xDEADBEEF #x10203040 262144 3 30 #f #t 0 0 1))
               (n2 (fed-encode-envelope-into! buf 0 h2 pl 0 pl-len key))
               (v2 (fed-firewall-admit-frame! fw 'alien-iso buf 0 n2 0 0 200 #t 0 80)))
          (check (fed-ingress-verdict-verdict v2) => 'reject-drop))
        ;; (d) Honest cross-silicon FP16/BF16 tie -> 1-wave tie reanchor, 0 slash!
        (let* ((h3 (make-fed-envelope-hdr
                     +fed-env-magic+ 1 +fed-sort-universal+ 1 +fed-kind-utf8-ast-lemma+ pl-len
                     #x1111 #x99 151936 4 30 #f #t 0 0 1))
               (n3 (fed-encode-envelope-into! buf 0 h3 pl 0 pl-len key))
               (v3 (fed-firewall-admit-frame! fw 'ascend-peer buf 0 n3 10 5 200 #t 12 10)))
          (check (fed-ingress-verdict-verdict v3) => 'tie-reanchor-one-wave)
          (check (fed-ingress-verdict-slashed-bond v3) => 0)
          (check (fed-ingress-verdict-gpu-waves v3) => 1))
        ;; (e) Byzantine drift -> slashed!
        (let* ((h4 (make-fed-envelope-hdr
                     +fed-env-magic+ 1 +fed-sort-universal+ 1 +fed-kind-utf8-ast-lemma+ pl-len
                     #x1111 #x99 151936 5 30 #f #t 0 0 1))
               (n4 (fed-encode-envelope-into! buf 0 h4 pl 0 pl-len key))
               (v4 (fed-firewall-admit-frame! fw 'byz-peer buf 0 n4 10 5 200 #t 45 10)))
          (check (fed-ingress-verdict-verdict v4) => 'slash-byzantine)
          (check (fed-ingress-verdict-slashed-bond v4) => 200))
        ;; (f) Open extensible envelope-sort dispatch: sort 3 rejected before registration,
        ;;     then admitted cleanly at 0 GPU waves once registered!
        (let* ((h5 (make-fed-envelope-hdr
                     +fed-env-magic+ 1 3 1 99 pl-len
                     #x1111 #x99 151936 6 20 #t #t 0 0 1))
               (n5 (fed-encode-envelope-into! buf 0 h5 pl 0 pl-len key)))
          (check (fed-envelope-sort-registered? fw 3) => #f)
          (let ((v5-unreg (fed-firewall-admit-frame! fw 'ext-peer buf 0 n5 10 5 200 #t 0 80)))
            (check (fed-ingress-verdict-verdict v5-unreg) => 'reject-drop))
          (fed-register-envelope-sort!
            fw 3 'spectral-gramian-summary
            (lambda (_fw hdr _src _off _eff ascent-ok? _obs _mrg)
              (and ascent-ok? (fx= (fed-envelope-hdr-payload-kind hdr) 99))))
          (check (fed-envelope-sort-registered? fw 3) => #t)
          (let ((v5-ok (fed-firewall-admit-frame! fw 'ext-peer buf 0 n5 10 5 200 #t 0 80)))
            (check (fed-ingress-verdict-verdict v5-ok) => 'mount-tier0-zero-gpu)
            (check (fed-ingress-verdict-mounted? v5-ok) => #t)
            (check (fed-ingress-verdict-gpu-waves v5-ok) => 0)))))

    (test-case "4. Live 32 MiB staging ring Tier-0 zero-GPU-wave lemma mount into L0 Morphism TLB"
      (install-native-leanpoo-proof-kernel-capability!)
      (dock-blind-interconnect-port-capability!)
      (reset-epistemic-federation-metrics!)
      (let* ((sgpt (sgpt-plasticity-runtime-create 8 2 tlb-capacity: 16))
             (rt   (epistemic-federation-runtime-create
                     #xAAAABBBBCCCC #x10203040 262144 #xCAFEBABE1234
                     sgpt-runtime: sgpt))
             (pl   (string->utf8 "(ascent-lemma (gcd-invariant a b))"))
             (plen (u8vector-length pl))
             (hdr  (make-fed-envelope-hdr
                     +fed-env-magic+ 1 +fed-sort-universal+ 1 +fed-kind-utf8-ast-lemma+ plen
                     #x777788889999 #x55667788 151936 1 25 #t #t 0 0 #b101)))
        (let-values (((lane off fbytes _tkt st)
                      (epistemic-federation-send-envelope! rt 'mac-ssm-peer 2 0 hdr pl 0 plen)))
          (check lane => 'primary-ring)
          (check off => +fed-bucket-one-base+)
          (check st => 0)
          (let* ((lanes (vector 1 0 1 1 0 1 0 1))
                 (v (epistemic-federation-receive-and-mount!
                      rt lane off fbytes 'mac-ssm-peer 15 5 200 #t 0 80
                      lemma-key: 'fed-gcd-lemma
                      lemma-fwht-lanes: lanes
                      lemma-fn: (lambda (x) (* x 3)))))
            (check (fed-ingress-verdict-verdict v) => 'mount-tier0-zero-gpu)
            (check (fed-ingress-verdict-mounted? v) => #t)
            (check (fed-ingress-verdict-gpu-waves v) => 0)
            (check (fed-ingress-verdict-cert-mask v) => +fed-full-obligation-mask+)
            (let-values (((mode res gpu-wakes _pr _zm)
                          (sgpt-plasticity-runtime-resolve-or-short-circuit!
                            sgpt 'fed-gcd-lemma lanes 14
                            (make-f32vector 8 0.0) 0 1 1 0.5 4)))
              (check mode => 'l0-morphism-hit)
              (check res => 42)
              (check gpu-wakes => 0))))
        (check (cdr (assq 'tier0-zero-gpu-mounts (epistemic-federation-metrics))) => 1)
        (check (cdr (assq 'l0-lemmas-installed (epistemic-federation-metrics))) => 1)
        (epistemic-federation-runtime-close! rt)))

    (test-case "5. Lossy UC chaos -> IP-escape idempotent deflection & Bucket-3 SIGKILL hot-takeover"
      (install-native-leanpoo-proof-kernel-capability!)
      (let ((drop-cap (make-native-blind-interconnect-port-capability
                        'chaos-uc-drop-cap
                        fault-hook: (lambda (_peer _off _len _tkt) +interconnect-status-uc-dropped+))))
        (with-blind-interconnect-port-capability drop-cap
          (lambda ()
            (let* ((rt   (epistemic-federation-runtime-create #xAAAABBBBCCCC #x10203040 262144 #xBEEF1234))
                   (pl   (string->utf8 "(uc-deflected-lemma-ok)"))
                   (plen (u8vector-length pl))
                   (hdr  (make-fed-envelope-hdr
                           +fed-env-magic+ 1 +fed-sort-universal+ 1 +fed-kind-utf8-ast-lemma+ plen
                           #x1111 #x22 151936 7 20 #t #t 0 0 1)))
              (let-values (((lane1 off1 fb1 _t1 _s1)
                            (epistemic-federation-send-envelope! rt 'uc-peer 1 0 hdr pl 0 plen)))
                (check lane1 => 'ip-escape-deflected)
                (let-values (((lane2 _o2 _f2 _t2 _s2)
                              (epistemic-federation-send-envelope! rt 'uc-peer 1 0 hdr pl 0 plen)))
                  (check lane2 => 'ip-escape-duplicate-suppressed))
                (let ((v (epistemic-federation-receive-and-mount!
                           rt lane1 off1 fb1 'uc-peer 10 5 200 #t 0 80)))
                  (check (fed-ingress-verdict-verdict v) => 'mount-tier0-zero-gpu)
                  (check (fed-ingress-verdict-gpu-waves v) => 0)))
              (epistemic-federation-runtime-close! rt)))))

      (dock-blind-interconnect-port-capability!)
      (let* ((rt   (epistemic-federation-runtime-create #xAAAABBBBCCCC #x10203040 262144 #xABCD5678))
             (slab (make-u8vector 4096 0)))
        (let lp ((i 0))
          (when (< i 4096)
            (u8vector-set! slab i (modulo (+ (* i 7) 13) 256))
            (lp (+ i 1))))
        (let-values (((ok? wslot woff fbytes gen)
                      (epistemic-federation-snapshot-sigma-cut! rt 'peer-a 0 slab 4096 30 #b1111)))
          (check ok? => #t)
          (check wslot => 1)
          (check woff => (+ +fed-bucket-three-base+ 8388608))
          (check gen => 1)
          (let-values (((bad? _ns _ng _v _p)
                        (epistemic-federation-sigkill-hot-takeover! rt 'peer-a wslot gen fbytes 16 200)))
            (check bad? => #f))
          (let-values (((tk-ok? nslot ngen v rec-slab)
                        (epistemic-federation-sigkill-hot-takeover! rt 'peer-a wslot gen fbytes 12 200)))
            (check tk-ok? => #t)
            (check nslot => 0)
            (check (> ngen gen) => #t)
            (check (fed-ingress-verdict-mounted? v) => #t)
            (check (fed-ingress-verdict-gpu-waves v) => 0)
            (check (equal? rec-slab slab) => #t)))
        (epistemic-federation-runtime-close! rt))

      (let ((composed (EnableEmmuEpistemicFederation (.o))))
        (check (element? EmmuEpistemicFederationFeatureContract composed) => #t)
        (check (eq? (.ref Feature 'contract) EmmuEpistemicFederationFeatureContract) => #t)))))
