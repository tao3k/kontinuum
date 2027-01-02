;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Types for `(actor-protocol +epistemic-federation)`:
;;;   - `Bucket-3` (`2 x 8 MiB` Ping-Pong) Live GPU `Σ_c^(4)` Split-Merkle `SIGKILL` Takeover
;;;   - `Bucket-1` (`64 KiB`) Heterogeneous Two-Sort Lemma Cartridge Transport & `Tier-C` Re-Anchor

(import (only-in :clan/poo/type define-type Record Exactly)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType)
        :std/sync/atomic)

(export
  EpistemicFederationFeatureContract
  (struct-out epistemic-federation-peer)
  (struct-out epistemic-tail-journal)
  (struct-out epistemic-takeover-outcome)
  (struct-out epistemic-bucket1-cartridge)
  (struct-out epistemic-bucket1-rx-verdict))

(declare (block) (standard-bindings) (extended-bindings))

(define-type EpistemicFederationFeatureContract
  (Record
    epistemic-federation:
    [(Record feature:                                  [(Exactly 'epistemic-federation)]
             epistemic-federation-peer-create:         [ProcedureType]
             epistemic-federation-peer-close!:         [ProcedureType]
             epistemic-federation-publish-cutset-slab!: [ProcedureType]
             epistemic-federation-publish-tail-journal!: [ProcedureType]
             epistemic-federation-ingest-b3-slab!:     [ProcedureType]
             epistemic-federation-recover-after-sigkill!: [ProcedureType]
             epistemic-federation-send-bucket1-cartridge!: [ProcedureType]
             epistemic-federation-harvest-bucket1-frames!: [ProcedureType]
             epistemic-federation-peer-stats:          [ProcedureType])]))

(defstruct epistemic-federation-peer
  ((local-did           : :string)
   (staging-ep          : :t)       ; `staging-transport-endpoint`
   (local-vocab-digest  : :integer)
   (local-weight-merkle : :integer)
   (local-layout-digest : :integer)
   (hmac-key-u64        : :integer)
   (eps-hw-milli        : :fixnum)
   (tau-cert-mnats      : :fixnum)
   (b3-active-slot      : :fixnum)
   (b3-commit-gen       : :integer)
   (b1-tx-cursor        : :fixnum)
   (tombstone-epoch     : :fixnum)
   (assembled-spine     : :integer)
   (assembled-total     : :fixnum)
   (assembled-count     : :fixnum)
   (assembled-slabs     : :t)       ; `#f` or vector of verified `u8vector` slabs
   (hdr-scratch         : :u8vector)
   (cq-tickets          : :u32vector)
   (cq-statuses         : :u32vector)
   (torn-reads-af       : AtomicFxBox)
   (torn-skipped-af     : AtomicFxBox)
   (b3-slabs-pub-af     : AtomicFxBox)
   (b3-slabs-rx-af      : AtomicFxBox)
   (b3-takeovers-af     : AtomicFxBox)
   (b1-sent-af          : AtomicFxBox)
   (b1-tier0-mount-af   : AtomicFxBox)
   (b1-tier1-mount-af   : AtomicFxBox)
   (b1-tie-reanchor-af  : AtomicFxBox)
   (b1-slashed-af       : AtomicFxBox)
   (b1-reject-drop-af   : AtomicFxBox))
  id: tao3k/kontinuum#epistemic-federation-peer
  final: #t)

(defstruct epistemic-tail-journal
  ((cut-pos           : :fixnum)
   (tail-tokens       : :list)
   (snap-dred-epoch   : :fixnum)
   (tomb-dred-epoch   : :fixnum)
   (weight-merkle-lo  : :integer)
   (layout-digest-u32 : :integer)
   (merkle-spine-lo   : :integer)
   (commit-gen        : :integer))
  id: tao3k/kontinuum#epistemic-tail-journal
  final: #t)

(defstruct epistemic-takeover-outcome
  ((ok?                : :boolean)
   (status             : :symbol)
   (recovered-slot     : :fixnum)
   (commit-gen         : :integer)
   (torn-slots-skipped : :fixnum)
   (reprefill-tokens   : :fixnum)
   (tail-replay-tokens : :fixnum)
   (tail-tokens        : :list)
   (eff-dred-epoch     : :fixnum)
   (restore-report     : :t))
  id: tao3k/kontinuum#epistemic-takeover-outcome
  final: #t)

(defstruct epistemic-bucket1-cartridge
  ((envelope-sort     : :symbol)   ; 'universal | 'isomorphic
   (encoding          : :symbol)   ; 'canonical-utf8-ast-proof | 'raw-token-or-kv | 'quaternary-cut-slab
   (weight-merkle-lo  : :integer)
   (layout-digest-u32 : :integer)
   (vocab-digest-u32  : :integer)
   (epoch-gen         : :integer)
   (claimed-risk-mnats : :fixnum)
   (has-tier0-ascent? : :boolean)
   (keyed-mac-lo      : :integer)
   (lineage-cone-mask : :integer)
   (prompt-utf8       : :string)
   (lemma-utf8        : :string)
   (ascent-proof-u8   : :u8vector))
  id: tao3k/kontinuum#epistemic-bucket1-cartridge
  final: #t)

(defstruct epistemic-bucket1-rx-verdict
  ((verdict           : :symbol)   ; 'reject-drop | 'mount-zero-gpu | 'tie-reanchor-one-wave | 'slash-byzantine
   (tier              : :symbol)   ; 'firewall | 'tier-0-ascent | 'tier-1-margin | 'isomorphic
   (gpu-waves         : :fixnum)
   (recv-margin-milli : :fixnum)
   (cartridge         : :t))
  id: tao3k/kontinuum#epistemic-bucket1-rx-verdict
  final: #t)
