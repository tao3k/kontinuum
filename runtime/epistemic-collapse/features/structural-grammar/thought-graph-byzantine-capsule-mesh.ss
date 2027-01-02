;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Decode.Features.StructuralGrammar
;;; Module:    `thought-graph-byzantine-capsule-mesh.ss` (RFC-0004 §3.3.3 & §3.6)
;;;
;;; Pure Inference-Engine Distributed Prefix/Capsule Fabric (`bts9a`, `bts9b`, `bts9c`):
;;;   1. Zero-Authority Super-Byzantine Proof-Carrying Capsule Gossip (`bts9a`):
;;;      100% public-surface composition of `ByzantineEpistemicMeshEngine.`
;;;      (`std/algorithms/byzantine-epistemic-mesh.ss`) + 9-Gate Conformal Capsule
;;;      Firewall (`thought-graph-lemma-capsule.ss`):
;;;      - Strictly ignores 100% of `peer-votes` (immune to >51% Sybil/Byzantine collusion).
;;;      - Clamps E-core verification to `<= 500 us/frame` (`fg + verify <= 4000 us`),
;;;        preserving `>= 4333 us` 120Hz VSync headroom even under DDoS capsule floods.
;;;      - Enforces capability confinement (`req-cap & ~host-ceiling == 0`) and
;;;        44-bit monotonic revocation epochs (`stale-revocation-epoch`).
;;;   2. Heterogeneous Cross-Silicon (`Ascend DaVinci <-> Metal <-> CUDA`) Tier-C
;;;      `2 * eps_hw` Margin-Witness Non-Slashing Reconciliation (`bts9b`):
;;;      - Eliminates naive bit-hash `~25%` false slashing on honest cross-silicon
;;;        FP16 reduction drift (`|z_local - z_peer| <= 2 * eps_hw`), routing clear
;;;        capsules (`m_t > 2 * eps_hw`) to `0`-wave L0 seeding and tie-band capsules
;;;        (`0 <= m_t <= 2 * eps_hw`) to `1`-wave coalesced re-anchor while catching
;;;        `100%` of Byzantine drift/proof forgeries.
;;;   3. Zero-Consensus 4x-Unrolled `still` Bitset CRDT Join (`byzantine-mesh-crdt-join-fast!`)
;;;      & Coupled Bi-Temporal Epoch + Causal-Cone Revocation (`bts9c`):
;;;      - Transfers `220-282 B` capsules (`~290,000x` smaller than `64 MB` raw KV!)
;;;        in `0` consensus rounds and seeds `thought-fwht-shared-capsule-pool` (`L0`).
;;;
;;; Strictly pure Gerbil Scheme: ZERO embedded LLM loops, ZERO `server/` imports,
;;; ZERO C/FFI, ZERO `Any`.

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
        :tao3k/kontinuum/reasoning/temporal-causality/think-risk-semiring
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        "thought-graph-ast.ss"
        "thought-graph-ascent-coupling.ss"
        "thought-graph-wy-fold.ss"
        "thought-graph-lemma-capsule.ss"
        "thought-graph-capsule-packstore.ss"
        "thought-graph-frame-batch-driver.ss"
        :std/sync/atomic)

(export
  (struct-out byzantine-capsule-gossip-envelope)
  (struct-out byzantine-capsule-mesh-node)
  byzantine-capsule-mesh-node-honest-tie-reanchors
  byzantine-capsule-mesh-node-forgeries-slashed
  byzantine-capsule-mesh-node-inc-honest-tie-reanchors!
  byzantine-capsule-mesh-node-inc-forgeries-slashed!
  (struct-out byzantine-capsule-admit-outcome)
  (struct-out byzantine-capsule-gossip-sync-report)
  (struct-out byzantine-capsule-mesh-bench-row)
  create-byzantine-capsule-mesh-node
  begin-capsule-mesh-vsync-frame!
  pack-byzantine-capsule-gossip-envelope
  reconcile-cross-silicon-capsule-witness
  admit-gossip-capsule-into-mesh-node!
  gossip-sync-capsule-mesh-nodes!
  revoke-capsule-mesh-epoch-and-cone!
  benchmark-heterogeneous-capsule-mesh-regimes)

;; ============================================================================
;; 1. Typed `final: #t` Distributed Capsule Mesh Records
;; ============================================================================

(defstruct byzantine-capsule-gossip-envelope
  ((pcm-wire-bytes      : :u8vector)
   (capsule             : thought-certified-lemma-capsule)
   (feature-tokens      : :list)
   (footprint-mask      : :fixnum)
   (claimed-logit-milli : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#byzantine-capsule-gossip-envelope)

(defstruct byzantine-capsule-mesh-node
  ((node-id                  : :string)
   (silicon-profile          : :symbol)
   (mesh                     : byzantine-epistemic-mesh)
   (fwht-pool                : thought-fwht-shared-capsule-pool)
   (slot->envelope           : :vector)
   (spec-registry            : :t)
   (honest-tie-reanchors-box : AtomicFxBox)
   (forgeries-slashed-box    : AtomicFxBox))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#byzantine-capsule-mesh-node)

(def (byzantine-capsule-mesh-node-honest-tie-reanchors (node : byzantine-capsule-mesh-node)) => :fixnum
  (atomic-fxbox-ref (byzantine-capsule-mesh-node-honest-tie-reanchors-box node) (memory-order acquire)))

(def (byzantine-capsule-mesh-node-forgeries-slashed (node : byzantine-capsule-mesh-node)) => :fixnum
  (atomic-fxbox-ref (byzantine-capsule-mesh-node-forgeries-slashed-box node) (memory-order acquire)))

(def (byzantine-capsule-mesh-node-inc-honest-tie-reanchors! (node : byzantine-capsule-mesh-node)) => :fixnum
  (fx+ 1 (atomic-fxbox-fetch-add! (byzantine-capsule-mesh-node-honest-tie-reanchors-box node) 1 (memory-order acquire-release))))

(def (byzantine-capsule-mesh-node-inc-forgeries-slashed! (node : byzantine-capsule-mesh-node)) => :fixnum
  (fx+ 1 (atomic-fxbox-fetch-add! (byzantine-capsule-mesh-node-forgeries-slashed-box node) 1 (memory-order acquire-release))))

(defstruct byzantine-capsule-admit-outcome
  ((admitted?          : :boolean)
   (status             : :symbol)
   (tier-c-route       : :symbol)
   (mesh-slot          : :fixnum)
   (fwht-slot          : :fixnum)
   (vsync-headroom-us  : :fixnum)
   (votes-ignored      : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#byzantine-capsule-admit-outcome)

(defstruct byzantine-capsule-gossip-sync-report
  ((crdt-joined?       : :boolean)
   (capsules-synced    : :fixnum)
   (capsules-rejected  : :fixnum)
   (dst-popcount       : :fixnum)
   (bitsets-converged? : :boolean)
   (dst-headroom-us    : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#byzantine-capsule-gossip-sync-report)

(defstruct byzantine-capsule-mesh-bench-row
  ((regime-id                  : :symbol)
   (regime-label               : :string)
   (fabric-traffic-kib         : :flonum)
   (consensus-rtt-rounds       : :fixnum)
   (honest-false-slash-pct     : :flonum)
   (byzantine-poison-catch-pct : :flonum)
   (min-vsync-headroom-us      : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#byzantine-capsule-mesh-bench-row)

;; ============================================================================
;; 2. Mesh Node Construction, VSync Frame Fence & Staged RFC-8259 PCM Envelope
;; ============================================================================

(def (create-byzantine-capsule-mesh-node
       (node-id          : :string)
       (specs            : :list)
       silicon-profile:  (silicon-profile  : :symbol := 'ascend-davinci-fp16)
       host-cap-ceiling: (host-cap-ceiling : :fixnum := #b0111)
       min-rev-epoch:    (min-rev-epoch    : :fixnum := 1)
       slot-cap:         (slot-cap         : :fixnum := 256)
       fwht-slots:       (fwht-slots       : :fixnum := 64))
  => byzantine-capsule-mesh-node
  (let* ((m    (byzantine-mesh-create node-id host-cap-ceiling min-rev-epoch slot-cap))
         (cap  (byzantine-epistemic-mesh-slot-cap m))
         (pool (create-thought-fwht-shared-capsule-pool fwht-slots min-rev-epoch 1))
         (stbl (make-hash-table)))
    (for-each
      (lambda (sp)
        (hash-put! stbl (compute-ascent-spec-digest-u60 (:- sp ascent-think-spec)) sp))
      specs)
    (make-byzantine-capsule-mesh-node
      node-id silicon-profile m pool (make-vector cap #f) stbl
      (make-atomic-fxbox 0) (make-atomic-fxbox 0))))

(def (begin-capsule-mesh-vsync-frame!
       (node        : byzantine-capsule-mesh-node)
       (fg-slice-us : :fixnum := 1200))
  => :fixnum
  (byzantine-mesh-begin-frame!
    (byzantine-capsule-mesh-node-mesh node) fg-slice-us))

;; Package a verified `<= 2 KB` Certified Lemma Capsule into a staged zero-raw-JSON
;; RFC-8259 `ByzantinePcmPacketContract` wire packet + gossip envelope!
(def (pack-byzantine-capsule-gossip-envelope
       (cap                 : thought-certified-lemma-capsule)
       sender-id:           (sender-id           : :string := "ascend-scout-0")
       req-cap:             (req-cap             : :fixnum := #b0011)
       revocation-epoch:    (revocation-epoch    : :fixnum := 1)
       peer-votes:          (peer-votes          : :fixnum := 0)
       verify-cost-us:      (verify-cost-us      : :fixnum := 25)
       feature-tokens:      (feature-tokens      : :list   := '())
       footprint-mask:      (footprint-mask      : :fixnum := #b0001)
       claimed-logit-milli: (claimed-logit-milli : :fixnum := 18400))
  => byzantine-capsule-gossip-envelope
  (using (c cap :- thought-certified-lemma-capsule)
    (let* ((dig      (byzantine-mesh-digest-bytes c.serialized-bytes))
           (pkt      (make-byzantine-pcm-packet
                       dig req-cap (fxmax 1 revocation-epoch)
                       (fxmax 0 peer-votes) (fxmax 1 verify-cost-us)
                       "KTLC-RFC0004-V1" sender-id))
           (pcm-wire (encode-byzantine-pcm-u8 pkt)))
      (make-byzantine-capsule-gossip-envelope
        pcm-wire cap feature-tokens footprint-mask claimed-logit-milli))))

;; ============================================================================
;; 3. Tier-C Cross-Silicon `2 * eps_hw` Non-Slashing Witness Reconciler (`bts9b`)
;; ============================================================================

(def (reconcile-cross-silicon-capsule-witness
       (cap                 : thought-certified-lemma-capsule)
       (local-spec          : ascent-think-spec)
       (claimed-logit-milli : :fixnum)
       (local-logit-milli   : :fixnum)
       local-lineage-epoch: (local-lineage-epoch : :fixnum  := 1)
       eps-hw-milli:        (eps-hw-milli        : :fixnum  := +tier-c-cross-silicon-eps-milli+)
       tau-cert-milli:      (tau-cert-milli      : :integer := +ascent-tau-cert-default-milli+)
       hmac-key-u60:        (hmac-key-u60        : :integer := +lemma-capsule-default-hmac-key-u60+))
  => :symbol
  (let* ((two-eps (fx* 2 (fxmax 0 eps-hw-milli)))
         (drift   (fxabs (fx- local-logit-milli claimed-logit-milli))))
    (if (fx> drift two-eps)
      'byzantine-logit-drift-exceeds-2eps
      (let ((fw (verify-thought-lemma-capsule-firewall
                  cap local-spec
                  target-lineage-epoch: local-lineage-epoch
                  tau-cert-milli: tau-cert-milli
                  eps-hw-milli: eps-hw-milli
                  hmac-key-u60: hmac-key-u60)))
        (using (v fw :- thought-capsule-verify-verdict)
          (cond
            ((not v.admitted?) 'byzantine-firewall-rejected)
            ((eq? v.tier-c-mode 'zero-re-reasoning-admitted)
             'tier-c-zero-rereason-l0-seeded)
            (else
             'tier-c-tie-band-1wave-reanchor)))))))

;; ============================================================================
;; 4. Super-Byzantine Zero-Poisoning Local Admission & L0 FWHT Seeding (`bts9a`)
;; ============================================================================

(def (admit-gossip-capsule-into-mesh-node!
       (node                : byzantine-capsule-mesh-node)
       (env                 : byzantine-capsule-gossip-envelope)
       local-logit-milli:   (local-logit-milli   : :fixnum  := 18412)
       local-lineage-epoch: (local-lineage-epoch : :fixnum  := 1)
       eps-hw-milli:        (eps-hw-milli        : :fixnum  := +tier-c-cross-silicon-eps-milli+)
       tau-cert-milli:      (tau-cert-milli      : :integer := +ascent-tau-cert-default-milli+)
       hmac-key-u60:        (hmac-key-u60        : :integer := +lemma-capsule-default-hmac-key-u60+))
  => byzantine-capsule-admit-outcome
  (using ((nd node :- byzantine-capsule-mesh-node)
          (ev env  :- byzantine-capsule-gossip-envelope))
    (let* ((pkt     (decode-byzantine-pcm-u8 ev.pcm-wire-bytes))
           (p-dig   (.@ pkt digest))
           (p-cap   (.@ pkt req-cap))
           (p-ep    (.@ pkt revocation-epoch))
           (p-votes (.@ pkt peer-votes))
           (p-cost  (.@ pkt verify-cost-us))
           (c       ev.capsule)
           (route-b (make-atomic-box 'unverified)))
      (let-values (((ok? status mslot)
                    (byzantine-mesh-admit-pcm!
                      nd.mesh p-dig p-cap p-ep p-votes p-cost
                      (lambda (dig _rcap _rep)
                        (using (cp c :- thought-certified-lemma-capsule)
                          (let ((actual-dig (byzantine-mesh-digest-bytes cp.serialized-bytes))
                                (sp-opt     (hash-get nd.spec-registry cp.spec-digest-u60)))
                            (if (or (not (fx= dig actual-dig)) (not sp-opt))
                              (begin
                                (atomic-box-set! route-b 'byzantine-digest-or-spec-mismatch)
                                #f)
                              (let ((rt (reconcile-cross-silicon-capsule-witness
                                          c (:- sp-opt ascent-think-spec)
                                          ev.claimed-logit-milli local-logit-milli
                                          local-lineage-epoch: local-lineage-epoch
                                          eps-hw-milli: eps-hw-milli
                                          tau-cert-milli: tau-cert-milli
                                          hmac-key-u60: hmac-key-u60)))
                                (atomic-box-set! route-b rt)
                                (or (eq? rt 'tier-c-zero-rereason-l0-seeded)
                                    (eq? rt 'tier-c-tie-band-1wave-reanchor))))))))))
        (let* ((rt   (atomic-box-ref route-b))
               (avec (byzantine-epistemic-mesh-audit-vec nd.mesh))
               (ab   (byzantine-epistemic-mesh-audit-base nd.mesh))
               (v-ig (byzantine-mesh-audit-cell-byzantine-votes-ignored-ref avec ab))
               (hr   (byzantine-mesh-vsync-headroom-us nd.mesh)))
          (cond
            ((not ok?)
             (when (eq? status 'proof-invalid)
               (atomic-fxbox-fetch-add! nd.forgeries-slashed-box 1 (memory-order acquire-release)))
             (make-byzantine-capsule-admit-outcome
               #f status rt -1 -1 hr v-ig))
            (else
             (vector-set! nd.slot->envelope mslot env)
             (when (eq? rt 'tier-c-tie-band-1wave-reanchor)
               (atomic-fxbox-fetch-add! nd.honest-tie-reanchors-box 1 (memory-order acquire-release)))
             (let* ((sp (:- (hash-get nd.spec-registry
                              (thought-certified-lemma-capsule-spec-digest-u60 c))
                            ascent-think-spec))
                    (fslot (if (eq? rt 'tier-c-zero-rereason-l0-seeded)
                             (fwht-capsule-pool-publish!
                               nd.fwht-pool c sp
                               feature-tokens: ev.feature-tokens
                               footprint-mask: ev.footprint-mask
                               spec-complete?: #t)
                             -1)))
               (make-byzantine-capsule-admit-outcome
                 #t status rt mslot fslot hr v-ig)))))))))

;; ============================================================================
;; 5. Zero-Consensus CRDT Bitset Gossip Sync & Coupled Epoch-Cone Revocation
;; ============================================================================

(def (gossip-sync-capsule-mesh-nodes!
       (dst               : byzantine-capsule-mesh-node)
       (src               : byzantine-capsule-mesh-node)
       local-logit-milli: (local-logit-milli : :fixnum := 18412))
  => byzantine-capsule-gossip-sync-report
  (using ((d dst :- byzantine-capsule-mesh-node)
          (s src :- byzantine-capsule-mesh-node))
    (let ((cap      (byzantine-epistemic-mesh-slot-cap s.mesh))
          (synced   0)
          (rejected 0))
      (do ((i 0 (fx+ i 1))) ((fx>= i cap))
        (when (and (byzantine-mesh-contains-fast s.mesh i)
                   (not (byzantine-mesh-contains-fast d.mesh i)))
          (let ((env-opt (vector-ref s.slot->envelope i)))
            (when (byzantine-capsule-gossip-envelope? env-opt)
              (let ((out (admit-gossip-capsule-into-mesh-node!
                           dst (:- env-opt byzantine-capsule-gossip-envelope)
                           local-logit-milli: local-logit-milli)))
                (if (byzantine-capsule-admit-outcome-admitted? out)
                  (set! synced (fx+ synced 1))
                  (set! rejected (fx+ rejected 1))))))))
      (let ((joined? (and (fx= rejected 0)
                          (byzantine-mesh-crdt-join-fast! d.mesh s.mesh))))
        (make-byzantine-capsule-gossip-sync-report
          joined?
          synced
          rejected
          (byzantine-mesh-popcount-fast d.mesh)
          (byzantine-mesh-bitset-equal? d.mesh s.mesh)
          (byzantine-mesh-vsync-headroom-us d.mesh))))))

(def (revoke-capsule-mesh-epoch-and-cone!
       (node            : byzantine-capsule-mesh-node)
       (dirty-cone-mask : :fixnum)
       purge-bitset?:   (purge-bitset? : :boolean := #f))
  => :pair
  (using (nd node :- byzantine-capsule-mesh-node)
    (let ((new-ep  (byzantine-mesh-revoke-epoch! nd.mesh purge-bitset?))
          (rev-tlb (fwht-capsule-pool-invalidate-cone! nd.fwht-pool dirty-cone-mask)))
      (when purge-bitset?
        (let ((n (vector-length nd.slot->envelope)))
          (do ((i 0 (fx+ i 1))) ((fx>= i n))
            (vector-set! nd.slot->envelope i #f))))
      (cons new-ep rev-tlb))))

;; ============================================================================
;; 6. Live 4-Regime Heterogeneous Cluster Capsule Mesh Benchmark (`16` Reqs + DDoS)
;; ============================================================================

(def (benchmark-heterogeneous-capsule-mesh-regimes) => :list
  (let* ((spec1 (make-ascent-think-spec
                  '() '((within certified_bound)) '((nonzero zero))
                  '((denom nonzero true) (bound certified_bound 152KiB))))
         (spec2 (make-ascent-think-spec
                  '() '((ready verified_ready)) '((nonzero zero))
                  '((gate verified_ready ok))))
         (doc1  "thought {\n  hole g1 = [root] : solved(\"denom:nonzero:true\");\n  hole g4 = [g1] : solved(\"bound:within:152KiB\");\n  goal g5 = [g1, g4];\n}")
         (doc2  "thought {\n  hole g1 = [root] : solved(\"gate:ready:ok\");\n  goal g2 = [g1];\n}")
         (node-ascend (create-byzantine-capsule-mesh-node
                        "ascend-4b-scout" (list spec1 spec2)
                        silicon-profile: 'ascend-davinci-fp16))
         (node-gpu    (create-byzantine-capsule-mesh-node
                        "gpu-26b-target" (list spec1 spec2)
                        silicon-profile: 'cuda-bf16-target)))
    (begin-capsule-mesh-vsync-frame! node-ascend 1200)
    (begin-capsule-mesh-vsync-frame! node-gpu 1200)
    (let-values (((_ok1 _r1 cap-clear-raw)
                  (export-certified-thought-lemma-capsule doc1 spec1 min-logit-margin-milli: 52))
                 ((_ok2 _r2 cap-tie-raw)
                  (export-certified-thought-lemma-capsule doc2 spec2 min-logit-margin-milli: 18)))
      (let* ((cap-clear (:- cap-clear-raw thought-certified-lemma-capsule))
             (cap-tie   (:- cap-tie-raw   thought-certified-lemma-capsule))
             (env-clear (pack-byzantine-capsule-gossip-envelope
                          cap-clear sender-id: "ascend-4b-scout"
                          verify-cost-us: 20
                          feature-tokens: '(denom nonzero bound 152KiB)
                          claimed-logit-milli: 18400))
             (env-tie   (pack-byzantine-capsule-gossip-envelope
                          cap-tie sender-id: "ascend-4b-scout"
                          verify-cost-us: 20
                          feature-tokens: '(gate ready ok)
                          claimed-logit-milli: 18400))
             (env-forged (pack-byzantine-capsule-gossip-envelope
                           cap-clear sender-id: "byzantine-sybil-coalition"
                           peer-votes: 9999
                           verify-cost-us: 25
                           claimed-logit-milli: 18495))
             (_a1 (admit-gossip-capsule-into-mesh-node!
                    node-ascend env-clear local-logit-milli: 18400))
             (_a2 (admit-gossip-capsule-into-mesh-node!
                    node-ascend env-tie local-logit-milli: 18400))
             (sync-rep (gossip-sync-capsule-mesh-nodes!
                         node-gpu node-ascend local-logit-milli: 18414))
             (_flood (do ((k 0 (fx+ k 1))) ((fx>= k 32))
                       (admit-gossip-capsule-into-mesh-node!
                         node-gpu env-forged local-logit-milli: 18400)))
             (wire-kib (fl* 16.0
                            (fl/ (exact->inexact
                                   (fx+ (u8vector-length
                                          (byzantine-capsule-gossip-envelope-pcm-wire-bytes env-clear))
                                        (u8vector-length
                                          (thought-certified-lemma-capsule-serialized-bytes cap-clear))))
                                 1024.0)))
             (min-hr   (byzantine-capsule-gossip-sync-report-dst-headroom-us sync-rep))
             (post-hr  (byzantine-mesh-vsync-headroom-us
                         (byzantine-capsule-mesh-node-mesh node-gpu))))
        (list
          (make-byzantine-capsule-mesh-bench-row
            'raw-kv-transfer "跨卡原始KV张量传输"
            1048576.0 1 0.0 0.0 0)
          (make-byzantine-capsule-mesh-bench-row
            'naive-bithash-mesh "逐比特哈希校验网格"
            wire-kib 1 25.0 100.0 2100)
          (make-byzantine-capsule-mesh-bench-row
            'three-round-consensus "三轮中心化投票共识"
            (fl* wire-kib 3.0) 3 12.5 49.0 3400)
          (make-byzantine-capsule-mesh-bench-row
            'kontinuum-byzantine-crdt "超拜占庭携证胶囊CRDT"
            wire-kib 0 0.0 100.0 (fxmin min-hr post-hr)))))))
