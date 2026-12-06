;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Bit-30 Fast-Lane Control RPC Wire Constants, Accessors & Frame Allocator
;;; (`server/actor-protocol/fast-rpc-wire.ss`, Lever H4 / H22 `< 800L` split).

(import :std/string/utf8
        :tao3k/kontinuum/server/actor-protocol/wire-frame-codec)

(export +frpc-op-health+
        +frpc-op-cancel-race-epoch+
        +frpc-op-fact-retract+
        +frpc-op-watch-probe+
        +frpc-op-step-ping+
        +frpc-op-shm-slab-desc+
        +frpc-op-expert-hint+
        +frpc-op-reply-ok+
        +frpc-op-reply-err+
        +frpc-op-shm-slab-desc-batch+
        +frpc-op-offheap-lane-hello+
        +frpc-op-merkle-kv-probe+
        +frpc-op-steal-branch+
        +frpc-op-flight-join+
        +frpc-op-draft-graft+
        +frpc-op-idwr-decide+
        +frpc-flag-req+
        +frpc-flag-reply+
        +frpc-flag-oneway+
        +frpc-hdr-bytes+
        +shm-slab-desc-bytes+
        +shm-batch-hdr-bytes+
        +shm-batch-entry-bytes+
        +shm-max-batch+
        +mkv-probe-hdr-bytes+
        +mkv-probe-sample-bytes+
        +mkv-probe-max-samples+
        +mkv-status-miss+
        +mkv-status-partial+
        +mkv-status-full-hit+
        +mkv-status-retracted+
        +bs-wire-bytes+
        +bs-verb-steal+
        +bs-verb-result+
        +bs-verb-cancel+
        +sf-wire-bytes+
        +sf-verb-join+
        +sf-verb-publish+
        +sf-verb-retract+
        +sf-wire-leader+
        +sf-wire-hit+
        +sf-wire-aborted+
        +sf-wire-poisoned+
        +sf-wire-bypass+
        +dg-hdr-bytes+
        +dg-max-toks+
        +idwr-rpc-wire-bytes+
        fast-rpc-message?
        fast-rpc-peer-did
        fast-rpc-opcode
        fast-rpc-flags
        fast-rpc-seqno
        fast-rpc-payload
        shm-desc-epoch
        shm-desc-region-id
        shm-desc-slot-idx
        shm-desc-byte-off
        shm-desc-byte-len
        shm-desc-digest64
        shm-desc-stream-id
        shm-desc-block-idx
        shm-batch-region-id
        shm-batch-stream-id
        shm-batch-count
        shm-batch-u64
        oh-hello-epoch
        oh-hello-flags
        oh-hello-n-lanes
        oh-hello-nonce
        oh-hello-ports
        oh-hello-host
        mkv-probe-root32
        mkv-probe-count
        mkv-probe-kt
        mkv-probe-flags
        mkv-probe-sample-idxs
        mkv-probe-sample-hashes
        bs-frame-branch-id
        bs-frame-race-epoch
        bs-frame-park-kt
        bs-frame-lease-word
        bs-frame-gen
        bs-frame-min-cut-pos
        bs-frame-block-count
        bs-frame-lease-ms
        bs-frame-verb
        bs-frame-status
        bs-frame-result-val
        bs-frame-root32
        bs-frame-result-digest
        fj-frame-key32
        fj-frame-fact-kt
        fj-frame-zone-mask
        fj-frame-result-digest
        fj-frame-verb
        fj-frame-status
        fj-frame-result-val
        dg-frame-model-digest
        dg-frame-zone-mask
        dg-frame-fact-kt
        dg-frame-quant-mode
        dg-frame-status
        dg-frame-max-w
        dg-frame-toks
        idwr-rpc-state-digest
        idwr-rpc-witness-u64
        idwr-rpc-num-options
        idwr-rpc-chosen-slot
        idwr-rpc-conf-milli
        idwr-rpc-profile-slot
        %alloc-frpc-frame)

(def +frpc-op-health+              1)
(def +frpc-op-cancel-race-epoch+   2)
(def +frpc-op-fact-retract+        3)
(def +frpc-op-watch-probe+         4)
(def +frpc-op-step-ping+           5)
(def +frpc-op-shm-slab-desc+       6)
(def +frpc-op-expert-hint+         7)
(def +frpc-op-reply-ok+            8)
(def +frpc-op-reply-err+           9)
(def +frpc-op-shm-slab-desc-batch+ 10) ;; H10a: compact 28 B/slot batched SHM descriptors
(def +frpc-op-offheap-lane-hello+  11) ;; H8b: Lane-0 HKDF session-key & port negotiation
(def +frpc-op-merkle-kv-probe+     12) ;; H14a: 48B root / sampled Causal Merkle KV probe
(def +frpc-op-steal-branch+        13) ;; H15: 96B fixed cross-process WSDeque branch steal
(def +frpc-op-flight-join+         14) ;; H17: 64B fixed cross-node single-flight join/publish
(def +frpc-op-draft-graft+         15) ;; H19: 32..284B algebraic speculative draft graft
(def +frpc-op-idwr-decide+         16) ;; IDWR Phase 2/3: 24B fixed Ensemble decision wave RPC

(def +frpc-flag-req+               0)
(def +frpc-flag-reply+             1)
(def +frpc-flag-oneway+            2)

(def +frpc-hdr-bytes+              10)
(def +shm-slab-desc-bytes+         40)  ;; exact O(1) wire descriptor size (Lean 4 Thm 5)
(def +shm-batch-hdr-bytes+         10)  ;; [4B region_id][4B stream_id][2B count]
(def +shm-batch-entry-bytes+       28)  ;; [8B ep][4B sl][4B len][8B digest64][4B bidx]
(def +shm-max-batch+               256)
(def +mkv-probe-hdr-bytes+         48)  ;; [root32:32][count/match:4][kt:8][flags/status:2][sc:2]
(def +mkv-probe-sample-bytes+      36)  ;; [idx:4][hash32:32]
(def +mkv-probe-max-samples+       256)
(def +mkv-status-miss+             0)
(def +mkv-status-partial+          1)
(def +mkv-status-full-hit+         2)
(def +mkv-status-retracted+        3)
(def +bs-wire-bytes+               96)  ;; exact O(1) STEAL_BRANCH payload (Lean 4 Thm 7)
(def +bs-verb-steal+               0)
(def +bs-verb-result+              1)
(def +bs-verb-cancel+              2)
(def +sf-wire-bytes+               64)  ;; exact O(1) FLIGHT_JOIN payload (fits 64x in 4 KiB)
(def +sf-verb-join+                0)
(def +sf-verb-publish+             1)
(def +sf-verb-retract+             2)
(def +sf-wire-leader+              0)
(def +sf-wire-hit+                 1)
(def +sf-wire-aborted+             2)
(def +sf-wire-poisoned+            3)
(def +sf-wire-bypass+              4)
(def +dg-hdr-bytes+                32)  ;; [md:8|zm:8|kt:8|qm:2|st:2|nt:2|mw:2]
(def +dg-max-toks+                 63)  ;; max 284B total (14x inside 4 KiB scratch)
(def +idwr-rpc-wire-bytes+         24)  ;; [state_digest:8|witness:8|k:2|slot:2|conf:2|prof:2]

;; --- Decoded message & wire payload accessors ---

(def (fast-rpc-message? msg) => :boolean
  (and (vector? msg) (fx= (vector-length msg) 6) (eq? (vector-ref msg 0) 'kont-fast-rpc)))
(def (fast-rpc-peer-did (msg : :vector)) => :string (:- (vector-ref msg 1) :string))
(def (fast-rpc-opcode (msg : :vector)) => :fixnum (:- (vector-ref msg 2) :fixnum))
(def (fast-rpc-flags (msg : :vector)) => :fixnum (:- (vector-ref msg 3) :fixnum))
(def (fast-rpc-seqno (msg : :vector)) => :fixnum (:- (vector-ref msg 4) :fixnum))
(def (fast-rpc-payload (msg : :vector)) (vector-ref msg 5))

(def (shm-desc-epoch (d : :vector)) (vector-ref d 0))
(def (shm-desc-region-id (d : :vector)) => :fixnum (:- (vector-ref d 1) :fixnum))
(def (shm-desc-slot-idx (d : :vector)) => :fixnum (:- (vector-ref d 2) :fixnum))
(def (shm-desc-byte-off (d : :vector)) => :fixnum (:- (vector-ref d 3) :fixnum))
(def (shm-desc-byte-len (d : :vector)) => :fixnum (:- (vector-ref d 4) :fixnum))
(def (shm-desc-digest64 (d : :vector)) (vector-ref d 5))
(def (shm-desc-stream-id (d : :vector)) => :fixnum (:- (vector-ref d 6) :fixnum))
(def (shm-desc-block-idx (d : :vector)) => :fixnum (:- (vector-ref d 7) :fixnum))

(def (shm-batch-region-id (b : :vector)) => :fixnum (:- (vector-ref b 0) :fixnum))
(def (shm-batch-stream-id (b : :vector)) => :fixnum (:- (vector-ref b 1) :fixnum))
(def (shm-batch-count (b : :vector)) => :fixnum (:- (vector-ref b 2) :fixnum))
(def (shm-batch-u64 (b : :vector)) (vector-ref b 3))

(def (oh-hello-epoch   (v : :vector)) (vector-ref v 0))
(def (oh-hello-flags   (v : :vector)) => :fixnum (:- (vector-ref v 1) :fixnum))
(def (oh-hello-n-lanes (v : :vector)) => :fixnum (:- (vector-ref v 2) :fixnum))
(def (oh-hello-nonce   (v : :vector)) => :u8vector (:- (vector-ref v 3) :u8vector))
(def (oh-hello-ports   (v : :vector)) => :list (:- (vector-ref v 4) :list))
(def (oh-hello-host    (v : :vector)) => :string (:- (vector-ref v 5) :string))

(def (mkv-probe-root32        (v : :vector)) => :u8vector (:- (vector-ref v 0) :u8vector))
(def (mkv-probe-count         (v : :vector)) => :fixnum   (:- (vector-ref v 1) :fixnum))
(def (mkv-probe-kt            (v : :vector))              (vector-ref v 2))
(def (mkv-probe-flags         (v : :vector)) => :fixnum   (:- (vector-ref v 3) :fixnum))
(def (mkv-probe-sample-idxs   (v : :vector))              (vector-ref v 4))
(def (mkv-probe-sample-hashes (v : :vector))              (vector-ref v 5))

(def (bs-frame-branch-id     (v : :vector))              (vector-ref v 0))
(def (bs-frame-race-epoch    (v : :vector))              (vector-ref v 1))
(def (bs-frame-park-kt       (v : :vector))              (vector-ref v 2))
(def (bs-frame-lease-word    (v : :vector))              (vector-ref v 3))
(def (bs-frame-gen           (v : :vector)) => :fixnum   (:- (vector-ref v 4) :fixnum))
(def (bs-frame-min-cut-pos   (v : :vector)) => :fixnum   (:- (vector-ref v 5) :fixnum))
(def (bs-frame-block-count   (v : :vector)) => :fixnum   (:- (vector-ref v 6) :fixnum))
(def (bs-frame-lease-ms      (v : :vector)) => :fixnum   (:- (vector-ref v 7) :fixnum))
(def (bs-frame-verb          (v : :vector)) => :fixnum   (:- (vector-ref v 8) :fixnum))
(def (bs-frame-status        (v : :vector)) => :fixnum   (:- (vector-ref v 9) :fixnum))
(def (bs-frame-result-val    (v : :vector)) => :fixnum   (:- (vector-ref v 10) :fixnum))
(def (bs-frame-root32        (v : :vector)) => :u8vector (:- (vector-ref v 11) :u8vector))
(def (bs-frame-result-digest (v : :vector))              (vector-ref v 12))

(def (fj-frame-key32         (v : :vector)) => :u8vector (:- (vector-ref v 0) :u8vector))
(def (fj-frame-fact-kt       (v : :vector))              (vector-ref v 1))
(def (fj-frame-zone-mask     (v : :vector))              (vector-ref v 2))
(def (fj-frame-result-digest (v : :vector))              (vector-ref v 3))
(def (fj-frame-verb          (v : :vector)) => :fixnum   (:- (vector-ref v 4) :fixnum))
(def (fj-frame-status        (v : :vector)) => :fixnum   (:- (vector-ref v 5) :fixnum))
(def (fj-frame-result-val    (v : :vector)) => :fixnum   (:- (vector-ref v 6) :fixnum))

(def (dg-frame-model-digest (v : :vector)) (vector-ref v 0))
(def (dg-frame-zone-mask    (v : :vector)) (vector-ref v 1))
(def (dg-frame-fact-kt      (v : :vector)) (vector-ref v 2))
(def (dg-frame-quant-mode   (v : :vector)) => :fixnum (:- (vector-ref v 3) :fixnum))
(def (dg-frame-status       (v : :vector)) => :fixnum (:- (vector-ref v 4) :fixnum))
(def (dg-frame-max-w        (v : :vector)) => :fixnum (:- (vector-ref v 5) :fixnum))
(def (dg-frame-toks         (v : :vector)) (vector-ref v 6))

(def (idwr-rpc-state-digest (v : :vector)) (vector-ref v 0))
(def (idwr-rpc-witness-u64  (v : :vector)) (vector-ref v 1))
(def (idwr-rpc-num-options  (v : :vector)) => :fixnum (:- (vector-ref v 2) :fixnum))
(def (idwr-rpc-chosen-slot  (v : :vector)) => :fixnum (:- (vector-ref v 3) :fixnum))
(def (idwr-rpc-conf-milli   (v : :vector)) => :fixnum (:- (vector-ref v 4) :fixnum))
(def (idwr-rpc-profile-slot (v : :vector)) => :fixnum (:- (vector-ref v 5) :fixnum))

;; --- Internal pre-framed Bit-30 header builder ---

(def (%alloc-frpc-frame (opcode : :fixnum) (flags : :fixnum) (seqno : :fixnum)
                        (aux : :fixnum) (actor-name : :string) (payload-len : :fixnum))
  (let* ((ab (if (fx= (string-length actor-name) 0) '#u8() (string->utf8 actor-name)))
         (al (u8vector-length ab))
         (body-len (fx+ +frpc-hdr-bytes+ (fx+ al payload-len))))
    (when (or (fx> al #xffff) (fx> body-len max-wire-frame-bytes))
      (error "fast-rpc frame exceeds bounds" al body-len))
    (let ((buf (make-u8vector (fx+ 4 body-len))))
      (write-u32-be! buf 0 (fxior +wire-fast-rpc-flag+ body-len))
      (u8vector-set! buf 4 (fxand opcode #xff))
      (u8vector-set! buf 5 (fxand flags #xff))
      (write-u32-be! buf 6 (fxand seqno #xffffffff))
      (write-u16-be! buf 10 al)
      (write-u16-be! buf 12 (fxand aux #xffff))
      (when (fx> al 0)
        (subu8vector-move! ab 0 al buf 14))
      (values buf (fx+ 14 al)))))
