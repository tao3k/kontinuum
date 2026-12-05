;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Bit-30 Typed Binary Fast-Lane Control RPC Codec
;;; (`server/actor-protocol/fast-rpc-codec.ss`, Lever H4).
;;;
;;; Bypasses generic `:std/actor/serde` reflection completely on hot control-plane
;;; verbs while sharing the persistent coalesced mTLS Lane-0 stream via the
;;; 3-way disjoint 2-bit header (`01` = `#x40000000`, `wire-frame-codec.ss`).
;;; Grounded in `dev/proofs/lean/ActorFastRpcAndShmArenaSafety.lean` (Thms 1-5).
;;;
;;; Body layout after the 4-byte BE header `(fxior +wire-fast-rpc-flag+ body-len)`:
;;;   [0]     opcode    (u8: 1..9)
;;;   [1]     flags     (u8: 0=REQ, 1=REPLY, 2=ONEWAY)
;;;   [2..5]  seqno     (u32-be)
;;;   [6..7]  actor-len (u16-be, 0 allowed for REPLY frames)
;;;   [8..9]  aux       (u16-be: auto-abort bool / ADR-0074 state / 0)
;;;   [10..10+al-1]     target actor UTF-8 bytes
;;;   [10+al..end]      opcode-specific binary payload (zero reflection!)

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
        +frpc-op-flight-join+ +frpc-op-draft-graft+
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
        +sf-wire-bypass+ +dg-hdr-bytes+ +dg-max-toks+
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
        encode-fast-rpc-health
        encode-fast-rpc-cancel-race
        encode-fast-rpc-fact-retract
        encode-fast-rpc-watch-probe
        encode-fast-rpc-step-ping
        encode-fast-rpc-shm-desc
        encode-fast-rpc-expert-hint
        encode-fast-rpc-reply-ok
        encode-fast-rpc-reply-err
        encode-fast-rpc-shm-desc-batch
        encode-fast-rpc-offheap-hello
        encode-fast-rpc-merkle-probe
        encode-fast-rpc-steal-branch
        encode-fast-rpc-flight-join encode-fast-rpc-draft-graft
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
        dg-frame-model-digest dg-frame-zone-mask dg-frame-fact-kt
        dg-frame-quant-mode dg-frame-status dg-frame-max-w dg-frame-toks
        decode-fast-rpc-body
        rx-read-fast-rpc-direct!)

(def +frpc-op-health+            1)
(def +frpc-op-cancel-race-epoch+ 2)
(def +frpc-op-fact-retract+      3)
(def +frpc-op-watch-probe+       4)
(def +frpc-op-step-ping+         5)
(def +frpc-op-shm-slab-desc+     6)
(def +frpc-op-expert-hint+       7)
(def +frpc-op-reply-ok+          8)
(def +frpc-op-reply-err+         9)
(def +frpc-op-shm-slab-desc-batch+ 10) ;; H10a: compact 28 B/slot batched SHM descriptors
(def +frpc-op-offheap-lane-hello+  11) ;; H8b: Lane-0 HKDF session-key & port negotiation
(def +frpc-op-merkle-kv-probe+     12) ;; H14a: 48B root / sampled Causal Merkle KV probe
(def +frpc-op-steal-branch+        13) ;; H15: 96B fixed cross-process WSDeque branch steal
(def +frpc-op-flight-join+         14) ;; H17: 64B fixed cross-node single-flight join/publish
(def +frpc-op-draft-graft+         15) ;; H19: 32..284B algebraic speculative draft graft

(def +frpc-flag-req+             0)
(def +frpc-flag-reply+           1)
(def +frpc-flag-oneway+          2)

(def +frpc-hdr-bytes+            10)
(def +shm-slab-desc-bytes+       40)  ;; exact O(1) wire descriptor size (Lean 4 Thm 5)
(def +shm-batch-hdr-bytes+       10)  ;; [4B region_id][4B stream_id][2B count]
(def +shm-batch-entry-bytes+     28)  ;; [8B ep][4B sl][4B len][8B digest64][4B bidx]
(def +shm-max-batch+             256)
(def +mkv-probe-hdr-bytes+       48)   ;; [root32:32][count/match:4][kt:8][flags/status:2][sc:2]
(def +mkv-probe-sample-bytes+    36)   ;; [idx:4][hash32:32]
(def +mkv-probe-max-samples+     256)
(def +mkv-status-miss+           0)
(def +mkv-status-partial+        1)
(def +mkv-status-full-hit+       2)
(def +mkv-status-retracted+      3)
(def +bs-wire-bytes+             96)   ;; exact O(1) STEAL_BRANCH payload (Lean 4 Thm 7)
(def +bs-verb-steal+             0)
(def +bs-verb-result+            1)
(def +bs-verb-cancel+            2)
(def +sf-wire-bytes+             64)   ;; exact O(1) FLIGHT_JOIN payload (fits 64x in 4 KiB)
(def +sf-verb-join+              0)
(def +sf-verb-publish+           1)
(def +sf-verb-retract+           2)
(def +sf-wire-leader+            0)
(def +sf-wire-hit+               1)
(def +sf-wire-aborted+           2)
(def +sf-wire-poisoned+          3)
(def +sf-wire-bypass+            4)
(def +dg-hdr-bytes+              32)   ;; [md:8|zm:8|kt:8|qm:2|st:2|nt:2|mw:2]
(def +dg-max-toks+               63)   ;; max 284B total (14x inside 4 KiB scratch)

;; --- Decoded message & 40-byte SHM descriptor accessors ---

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

;; --- Pre-framed Bit-30 encoders (each returns `(cons 'framed :u8vector)`) ---

(def (encode-fast-rpc-health (actor-name : :string) (seqno : :fixnum := 0)
                             (flags : :fixnum := +frpc-flag-req+))
  (let-values (((buf _off) (%alloc-frpc-frame +frpc-op-health+ flags seqno 0 actor-name 0)))
    (cons 'framed buf)))

(def (encode-fast-rpc-cancel-race (actor-name : :string) race-epoch (race-id : :string)
                                  (seqno : :fixnum := 0) (flags : :fixnum := +frpc-flag-oneway+))
  (let* ((rb (string->utf8 race-id))
         (rl (u8vector-length rb)))
    (when (fx> rl #xffff) (error "cancel-race id exceeds u16" rl))
    (let-values (((buf off) (%alloc-frpc-frame +frpc-op-cancel-race-epoch+ flags seqno 0
                                               actor-name (fx+ 10 rl))))
      (write-u64-be! buf off race-epoch)
      (write-u16-be! buf (fx+ off 8) rl)
      (when (fx> rl 0) (subu8vector-move! rb 0 rl buf (fx+ off 10)))
      (cons 'framed buf))))

(def (encode-fast-rpc-fact-retract (actor-name : :string) (auto-abort? : :boolean)
                                   (roots : :list) (seqno : :fixnum := 0)
                                   (flags : :fixnum := +frpc-flag-oneway+))
  (let* ((rbs (map (lambda (r) (string->utf8 (:- r :string))) roots))
         (nr  (length rbs))
         (plen (let lp ((xs rbs) (acc 2))
                 (if (null? xs) acc
                     (let ((l (u8vector-length (:- (car xs) :u8vector))))
                       (when (fx> l #xffff) (error "fact-retract root exceeds u16" l))
                       (lp (cdr xs) (fx+ acc (fx+ 2 l))))))))
    (when (fx> nr #xffff) (error "fact-retract root count exceeds u16" nr))
    (let-values (((buf off) (%alloc-frpc-frame +frpc-op-fact-retract+ flags seqno
                                               (if auto-abort? 1 0) actor-name plen)))
      (write-u16-be! buf off nr)
      (let lp ((xs rbs) (pos (fx+ off 2)))
        (unless (null? xs)
          (let* ((b (:- (car xs) :u8vector))
                 (l (u8vector-length b)))
            (write-u16-be! buf pos l)
            (when (fx> l 0) (subu8vector-move! b 0 l buf (fx+ pos 2)))
            (lp (cdr xs) (fx+ pos (fx+ 2 l))))))
      (cons 'framed buf))))

(def (encode-fast-rpc-watch-probe (actor-name : :string) (key : :string)
                                  (seqno : :fixnum := 0) (flags : :fixnum := +frpc-flag-req+))
  (let* ((kb (string->utf8 key))
         (kl (u8vector-length kb)))
    (when (fx> kl #xffff) (error "watch-probe key exceeds u16" kl))
    (let-values (((buf off) (%alloc-frpc-frame +frpc-op-watch-probe+ flags seqno 0
                                               actor-name (fx+ 2 kl))))
      (write-u16-be! buf off kl)
      (when (fx> kl 0) (subu8vector-move! kb 0 kl buf (fx+ off 2)))
      (cons 'framed buf))))

(def (encode-fast-rpc-step-ping (actor-name : :string) a b c
                                (seqno : :fixnum := 0) (flags : :fixnum := +frpc-flag-oneway+))
  (let-values (((buf off) (%alloc-frpc-frame +frpc-op-step-ping+ flags seqno 0 actor-name 24)))
    (write-u64-be! buf off a)
    (write-u64-be! buf (fx+ off 8) b)
    (write-u64-be! buf (fx+ off 16) c)
    (cons 'framed buf)))

;; Exact 40-byte O(1) zero-copy SHM slab descriptor (independent of slab payload size!).
(def (encode-fast-rpc-shm-desc (actor-name : :string)
                               epoch (region-id : :fixnum) (slot-idx : :fixnum)
                               (byte-off : :fixnum) (byte-len : :fixnum)
                               fnv64 (stream-id : :fixnum) (block-idx : :fixnum)
                               (seqno : :fixnum := 0) (flags : :fixnum := +frpc-flag-oneway+))
  (let-values (((buf off) (%alloc-frpc-frame +frpc-op-shm-slab-desc+ flags seqno 0
                                             actor-name +shm-slab-desc-bytes+)))
    (write-u64-be! buf off epoch)
    (write-u32-be! buf (fx+ off 8) region-id)
    (write-u32-be! buf (fx+ off 12) slot-idx)
    (write-u32-be! buf (fx+ off 16) byte-off)
    (write-u32-be! buf (fx+ off 20) byte-len)
    (write-u64-be! buf (fx+ off 24) fnv64)
    (write-u32-be! buf (fx+ off 32) stream-id)
    (write-u32-be! buf (fx+ off 36) block-idx)
    (cons 'framed buf)))

(def (encode-fast-rpc-expert-hint (actor-name : :string) (model-id : :string)
                                  (layer : :fixnum) (expert-id : :fixnum)
                                  (adr74-state : :fixnum) epoch (node-id : :string)
                                  (seqno : :fixnum := 0) (flags : :fixnum := +frpc-flag-oneway+))
  (let* ((mb (string->utf8 model-id)) (ml (u8vector-length mb))
         (nb (string->utf8 node-id))  (nl (u8vector-length nb))
         (plen (fx+ 18 (fx+ ml nl))))
    (when (or (fx> ml #xffff) (fx> nl #xffff))
      (error "expert-hint string exceeds u16" ml nl))
    (let-values (((buf off) (%alloc-frpc-frame +frpc-op-expert-hint+ flags seqno
                                               (fxand adr74-state #x7) actor-name plen)))
      (write-u16-be! buf off layer)
      (write-u32-be! buf (fx+ off 2) expert-id)
      (write-u64-be! buf (fx+ off 6) epoch)
      (write-u16-be! buf (fx+ off 14) ml)
      (when (fx> ml 0) (subu8vector-move! mb 0 ml buf (fx+ off 16)))
      (let ((p2 (fx+ off (fx+ 16 ml))))
        (write-u16-be! buf p2 nl)
        (when (fx> nl 0) (subu8vector-move! nb 0 nl buf (fx+ p2 2))))
      (cons 'framed buf))))

(def (encode-fast-rpc-reply-ok (seqno : :fixnum) val (actor-name : :string := ""))
  (let-values (((buf off) (%alloc-frpc-frame +frpc-op-reply-ok+ +frpc-flag-reply+
                                             seqno 0 actor-name 8)))
    (write-u64-be! buf off val)
    (cons 'framed buf)))

(def (encode-fast-rpc-reply-err (seqno : :fixnum) (code : :fixnum) (msg : :string)
                                (actor-name : :string := ""))
  (let* ((mb (string->utf8 msg)) (ml (u8vector-length mb)))
    (when (fx> ml #xffff) (error "reply-err message exceeds u16" ml))
    (let-values (((buf off) (%alloc-frpc-frame +frpc-op-reply-err+ +frpc-flag-reply+
                                               seqno 0 actor-name (fx+ 4 ml))))
      (write-u16-be! buf off code)
      (write-u16-be! buf (fx+ off 2) ml)
      (when (fx> ml 0) (subu8vector-move! mb 0 ml buf (fx+ off 4)))
      (cons 'framed buf))))

;; H10a: Pack `count` (1..256) flat `u64vector[4*count]` SHM descriptors straight
;; into ONE Bit-30 opcode-10 frame (10B header + 28B/slot, zero per-slot Scheme allocs!).
(def (encode-fast-rpc-shm-desc-batch (actor-name : :string) (region-id : :fixnum)
                                     (stream-id : :fixnum) (count : :fixnum) entries-u64
                                     (seqno : :fixnum := 0) (flags : :fixnum := +frpc-flag-oneway+))
  (when (or (fx<= count 0) (fx> count +shm-max-batch+))
    (error "shm-desc-batch count out of range" count))
  (let ((plen (fx+ +shm-batch-hdr-bytes+ (fx* count +shm-batch-entry-bytes+))))
    (let-values (((buf off) (%alloc-frpc-frame +frpc-op-shm-slab-desc-batch+ flags seqno 0
                                               actor-name plen)))
      (write-u32-be! buf off region-id)
      (write-u32-be! buf (fx+ off 4) stream-id)
      (write-u16-be! buf (fx+ off 8) count)
      (let lp ((i 0) (p (fx+ off +shm-batch-hdr-bytes+)))
        (when (fx< i count)
          (let* ((k    (fx* i 4))
                 (ep   (u64vector-ref entries-u64 k))
                 (slbl (u64vector-ref entries-u64 (fx+ k 1)))
                 (dig  (u64vector-ref entries-u64 (fx+ k 2)))
                 (bidx (:- (bitwise-and (u64vector-ref entries-u64 (fx+ k 3)) #xffffffff) :fixnum))
                 (sl   (:- (bitwise-and (arithmetic-shift slbl -32) #xffffffff) :fixnum))
                 (bl   (:- (bitwise-and slbl #xffffffff) :fixnum)))
            (write-u64-be! buf p ep)
            (write-u32-be! buf (fx+ p 8) sl)
            (write-u32-be! buf (fx+ p 12) bl)
            (write-u64-be! buf (fx+ p 16) dig)
            (write-u32-be! buf (fx+ p 24) bidx)
            (lp (fx+ i 1) (fx+ p +shm-batch-entry-bytes+)))))
      (cons 'framed buf))))

(def (oh-hello-epoch   (v : :vector)) (vector-ref v 0))
(def (oh-hello-flags   (v : :vector)) => :fixnum (:- (vector-ref v 1) :fixnum))
(def (oh-hello-n-lanes (v : :vector)) => :fixnum (:- (vector-ref v 2) :fixnum))
(def (oh-hello-nonce   (v : :vector)) => :u8vector (:- (vector-ref v 3) :u8vector))
(def (oh-hello-ports   (v : :vector)) => :list (:- (vector-ref v 4) :list))
(def (oh-hello-host    (v : :vector)) => :string (:- (vector-ref v 5) :string))

;; H8b: Authenticated Lane-0 session handshake frame (opcode 11):
;;   [epoch:8][flags:2][n_lanes:2][n_ports:2][nonce:32][ports:2*n_ports][hlen:2][host_utf8]
(def (encode-fast-rpc-offheap-hello (actor-name : :string) rekey-epoch (hflags : :fixnum)
                                    (n-lanes : :fixnum) (nonce32 : :u8vector)
                                    (ports : :list := '()) (host-ip : :string := "")
                                    (seqno : :fixnum := 0) (frame-flags : :fixnum := +frpc-flag-req+))
  (unless (fx= (u8vector-length nonce32) 32)
    (error "offheap-hello nonce must be 32 bytes" (u8vector-length nonce32)))
  (let* ((np (length ports))
         (hb (string->utf8 host-ip))
         (hl (u8vector-length hb))
         (plen (fx+ 48 (fx+ (fx* np 2) hl))))
    (when (or (fx> np 16) (fx> hl 255))
      (error "offheap-hello ports/host out of bounds" np hl))
    (let-values (((buf off) (%alloc-frpc-frame +frpc-op-offheap-lane-hello+ frame-flags seqno 0
                                               actor-name plen)))
      (write-u64-be! buf off rekey-epoch)
      (write-u16-be! buf (fx+ off 8) hflags)
      (write-u16-be! buf (fx+ off 10) n-lanes)
      (write-u16-be! buf (fx+ off 12) np)
      (subu8vector-move! nonce32 0 32 buf (fx+ off 14))
      (let lp ((p (fx+ off 46)) (xs ports))
        (if (null? xs)
          (begin
            (write-u16-be! buf p hl)
            (when (fx> hl 0) (subu8vector-move! hb 0 hl buf (fx+ p 2))))
          (begin
            (write-u16-be! buf p (:- (car xs) :fixnum))
            (lp (fx+ p 2) (cdr xs)))))
      (cons 'framed buf))))

(def (mkv-probe-root32        (v : :vector)) => :u8vector (:- (vector-ref v 0) :u8vector))
(def (mkv-probe-count         (v : :vector)) => :fixnum   (:- (vector-ref v 1) :fixnum))
(def (mkv-probe-kt            (v : :vector))              (vector-ref v 2))
(def (mkv-probe-flags         (v : :vector)) => :fixnum   (:- (vector-ref v 3) :fixnum))
(def (mkv-probe-sample-idxs   (v : :vector))              (vector-ref v 4))
(def (mkv-probe-sample-hashes (v : :vector))              (vector-ref v 5))

;; H14a: Uniform 48-byte Bit-30 opcode-12 Causal Merkle KV-Prefix probe/reply:
;;   [root32:32][count_or_match:4][kt:8][flags_or_status:2][sample_cnt:2]
;;   + optional `sample_cnt` pairs of `[block_idx:4][hash32:32]`.
(def (encode-fast-rpc-merkle-probe (actor-name : :string) (root32 : :u8vector)
                                   (count-or-match : :fixnum) kt
                                   (pflags : :fixnum := 0)
                                   (sample-idxs :? :t := #f)
                                   (sample-hashes :? :t := #f)
                                   (seqno : :fixnum := 0)
                                   (frame-flags : :fixnum := +frpc-flag-req+))
  (unless (fx= (u8vector-length root32) 32)
    (error "merkle-probe root32 must be 32 bytes" (u8vector-length root32)))
  (let* ((sc (if sample-idxs (u32vector-length sample-idxs) 0))
         (plen (fx+ +mkv-probe-hdr-bytes+ (fx* sc +mkv-probe-sample-bytes+))))
    (when (fx> sc +mkv-probe-max-samples+)
      (error "merkle-probe sample count exceeds max" sc))
    (when (and (fx> sc 0)
               (or (not (u8vector? sample-hashes))
                   (fx< (u8vector-length (:- sample-hashes :u8vector)) (fx* sc 32))))
      (error "merkle-probe sample-hashes too short" sc))
    (let-values (((buf off) (%alloc-frpc-frame +frpc-op-merkle-kv-probe+ frame-flags seqno 0
                                               actor-name plen)))
      (subu8vector-move! root32 0 32 buf off)
      (write-u32-be! buf (fx+ off 32) count-or-match)
      (write-u64-be! buf (fx+ off 36) kt)
      (write-u16-be! buf (fx+ off 44) pflags)
      (write-u16-be! buf (fx+ off 46) sc)
      (when (fx> sc 0)
        (let ((sh (:- sample-hashes :u8vector)))
          (let lp ((i 0) (p (fx+ off +mkv-probe-hdr-bytes+)))
            (when (fx< i sc)
              (let ((h0 (fx* i 32)))
                (write-u32-be! buf p (:- (u32vector-ref sample-idxs i) :fixnum))
                (subu8vector-move! sh h0 (fx+ h0 32) buf (fx+ p 4))
                (lp (fx+ i 1) (fx+ p +mkv-probe-sample-bytes+)))))))
      (cons 'framed buf))))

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

;; H15: Exact 96-byte Bit-30 opcode-13 `STEAL_BRANCH` payload (fits 42x in 4 KiB RX scratch):
;;   [0..7] branch_id | [8..15] race_epoch | [16..23] park_kt | [24..31] lease_word64
;;   [32..35] gen | [36..39] min_cut_pos | [40..43] block_count | [44..47] lease_ms
;;   [48..49] verb | [50..51] status | [52..55] result_val | [56..87] merkle_root32
;;   [88..95] result_digest64
(def (encode-fast-rpc-steal-branch (actor-name : :string)
                                   branch-id race-epoch park-kt lease-word
                                   (gen : :fixnum) (min-cut-pos : :fixnum)
                                   (block-count : :fixnum) (lease-ms : :fixnum)
                                   (verb : :fixnum) (status : :fixnum)
                                   (result-val : :fixnum) (root32 : :u8vector)
                                   result-digest64
                                   (seqno : :fixnum := 0)
                                   (frame-flags : :fixnum := +frpc-flag-req+))
  (unless (fx= (u8vector-length root32) 32)
    (error "steal-branch root32 must be 32 bytes" (u8vector-length root32)))
  (let-values (((buf off) (%alloc-frpc-frame +frpc-op-steal-branch+ frame-flags seqno 0
                                             actor-name +bs-wire-bytes+)))
    (write-u64-be! buf off branch-id)
    (write-u64-be! buf (fx+ off 8) race-epoch)
    (write-u64-be! buf (fx+ off 16) park-kt)
    (write-u64-be! buf (fx+ off 24) lease-word)
    (write-u32-be! buf (fx+ off 32) gen)
    (write-u32-be! buf (fx+ off 36) min-cut-pos)
    (write-u32-be! buf (fx+ off 40) block-count)
    (write-u32-be! buf (fx+ off 44) lease-ms)
    (write-u16-be! buf (fx+ off 48) verb)
    (write-u16-be! buf (fx+ off 50) status)
    (write-u32-be! buf (fx+ off 52) result-val)
    (subu8vector-move! root32 0 32 buf (fx+ off 56))
    (write-u64-be! buf (fx+ off 88) result-digest64)
    (cons 'framed buf)))

(def (fj-frame-key32         (v : :vector)) => :u8vector (:- (vector-ref v 0) :u8vector))
(def (fj-frame-fact-kt       (v : :vector))              (vector-ref v 1))
(def (fj-frame-zone-mask     (v : :vector))              (vector-ref v 2))
(def (fj-frame-result-digest (v : :vector))              (vector-ref v 3))
(def (fj-frame-verb          (v : :vector)) => :fixnum   (:- (vector-ref v 4) :fixnum))
(def (fj-frame-status        (v : :vector)) => :fixnum   (:- (vector-ref v 5) :fixnum))
(def (fj-frame-result-val    (v : :vector)) => :fixnum   (:- (vector-ref v 6) :fixnum))

;; H17: Exact 64-byte Bit-30 opcode-14 `FLIGHT_JOIN` payload (fits 64x in 4 KiB scratch):
;;   [0..31] key32 | [32..39] fact_kt | [40..47] zone_mask | [48..55] result_digest64
;;   [56..57] verb | [58..59] status  | [60..63] result_val
(def (encode-fast-rpc-flight-join (actor-name : :string) (key32 : :u8vector)
                                  fact-kt zone-mask result-digest64
                                  (verb : :fixnum) (status : :fixnum)
                                  (result-val : :fixnum)
                                  (seqno : :fixnum := 0)
                                  (frame-flags : :fixnum := +frpc-flag-req+))
  (unless (fx= (u8vector-length key32) 32)
    (error "flight-join key32 must be 32 bytes" (u8vector-length key32)))
  (let-values (((buf off) (%alloc-frpc-frame +frpc-op-flight-join+ frame-flags seqno 0
                                             actor-name +sf-wire-bytes+)))
    (subu8vector-move! key32 0 32 buf off)
    (write-u64-be! buf (fx+ off 32) fact-kt)
    (write-u64-be! buf (fx+ off 40) zone-mask)
    (write-u64-be! buf (fx+ off 48) result-digest64)
    (write-u16-be! buf (fx+ off 56) verb)
    (write-u16-be! buf (fx+ off 58) status)
    (write-u32-be! buf (fx+ off 60) result-val)
    (cons 'framed buf)))

(def (dg-frame-model-digest (v : :vector)) (vector-ref v 0))
(def (dg-frame-zone-mask    (v : :vector)) (vector-ref v 1))
(def (dg-frame-fact-kt      (v : :vector)) (vector-ref v 2))
(def (dg-frame-quant-mode   (v : :vector)) => :fixnum (:- (vector-ref v 3) :fixnum))
(def (dg-frame-status       (v : :vector)) => :fixnum (:- (vector-ref v 4) :fixnum))
(def (dg-frame-max-w        (v : :vector)) => :fixnum (:- (vector-ref v 5) :fixnum))
(def (dg-frame-toks         (v : :vector)) (vector-ref v 6))

;; H19: Bit-30 opcode-15 `DRAFT_GRAFT` (`32 + 4 * n_toks <= 284 B`, n_toks in 0..63).
(def (encode-fast-rpc-draft-graft (actor-name : :string) model-digest zone-mask fact-kt
                                  (quant-mode : :fixnum) (status : :fixnum) (max-w : :fixnum)
                                  toks-u32 (nt-opt : :fixnum := -1)
                                  (seqno : :fixnum := 0) (frame-flags : :fixnum := +frpc-flag-req+))
  (let ((nt (if (fx< nt-opt 0) (if toks-u32 (u32vector-length toks-u32) 0) nt-opt)))
    (when (or (fx< nt 0) (fx> nt +dg-max-toks+)) (error "draft-graft n_toks out of range" nt))
    (let-values (((buf off) (%alloc-frpc-frame +frpc-op-draft-graft+ frame-flags seqno 0
                                               actor-name (fx+ +dg-hdr-bytes+ (fx* nt 4)))))
      (write-u64-be! buf off model-digest)
      (write-u64-be! buf (fx+ off 8) zone-mask)
      (write-u64-be! buf (fx+ off 16) fact-kt)
      (write-u16-be! buf (fx+ off 24) quant-mode)
      (write-u16-be! buf (fx+ off 26) status)
      (write-u16-be! buf (fx+ off 28) nt)
      (write-u16-be! buf (fx+ off 30) max-w)
      (let lp ((i 0) (p (fx+ off +dg-hdr-bytes+)))
        (when (fx< i nt)
          (write-u32-be! buf p (:- (u32vector-ref toks-u32 i) :fixnum))
          (lp (fx+ i 1) (fx+ p 4))))
      (cons 'framed buf))))

;; --- Direct zero-serde Bit-30 body decoder (operates on reusable RX scratch!) ---

(def (decode-fast-rpc-body (peer-did : :string) (buf : :u8vector) (body-len : :fixnum)
                           (base : :fixnum := 0))
  (when (fx< body-len +frpc-hdr-bytes+)
    (error "truncated fast-rpc frame header" body-len))
  (let* ((end    (fx+ base body-len))
         (op     (u8vector-ref buf base))
         (flags  (u8vector-ref buf (fx+ base 1)))
         (seqno  (decode-u32-be buf (fx+ base 2)))
         (al     (decode-u16-be buf (fx+ base 6)))
         (aux    (decode-u16-be buf (fx+ base 8)))
         (a-pos  (fx+ base +frpc-hdr-bytes+))
         (p-pos  (fx+ a-pos al)))
    (when (fx> p-pos end)
      (error "corrupt fast-rpc actor length" al body-len))
    (let* ((aname (if (fx= al 0) "" (utf8->string buf a-pos p-pos)))
           (plen  (fx- end p-pos))
           (payload
            (cond
             ((fx= op +frpc-op-health+)
              (unless (fx= plen 0) (error "bad health fast-rpc len" plen))
              #f)
             ((fx= op +frpc-op-cancel-race-epoch+)
              (when (fx< plen 10) (error "truncated cancel-race" plen))
              (let ((ep (decode-u64-be buf p-pos))
                    (rl (decode-u16-be buf (fx+ p-pos 8))))
                (unless (fx= (fx+ 10 rl) plen) (error "corrupt cancel-race len" rl plen))
                (vector ep (utf8->string buf (fx+ p-pos 10) end))))
             ((fx= op +frpc-op-fact-retract+)
              (when (fx< plen 2) (error "truncated fact-retract" plen))
              (let ((nr (decode-u16-be buf p-pos)))
                (let lp ((i 0) (pos (fx+ p-pos 2)) (acc '()))
                  (if (fx>= i nr)
                    (begin
                      (unless (fx= pos end) (error "trailing fact-retract bytes" pos end))
                      (vector (not (fx= aux 0)) (reverse acc)))
                    (begin
                      (when (fx> (fx+ pos 2) end) (error "truncated fact-retract root len"))
                      (let* ((l (decode-u16-be buf pos))
                             (nxt (fx+ pos (fx+ 2 l))))
                        (when (fx> nxt end) (error "truncated fact-retract root bytes" l))
                        (lp (fx+ i 1) nxt (cons (utf8->string buf (fx+ pos 2) nxt) acc))))))))
             ((fx= op +frpc-op-watch-probe+)
              (when (fx< plen 2) (error "truncated watch-probe" plen))
              (let ((kl (decode-u16-be buf p-pos)))
                (unless (fx= (fx+ 2 kl) plen) (error "corrupt watch-probe len" kl plen))
                (utf8->string buf (fx+ p-pos 2) end)))
             ((fx= op +frpc-op-step-ping+)
              (unless (fx= plen 24) (error "bad step-ping len" plen))
              (vector (decode-u64-be buf p-pos)
                      (decode-u64-be buf (fx+ p-pos 8))
                      (decode-u64-be buf (fx+ p-pos 16))))
             ((fx= op +frpc-op-shm-slab-desc+)
              (unless (fx= plen +shm-slab-desc-bytes+) (error "bad shm-slab-desc len" plen))
              (vector (decode-u64-be buf p-pos)
                      (decode-u32-be buf (fx+ p-pos 8))
                      (decode-u32-be buf (fx+ p-pos 12))
                      (decode-u32-be buf (fx+ p-pos 16))
                      (decode-u32-be buf (fx+ p-pos 20))
                      (decode-u64-be buf (fx+ p-pos 24))
                      (decode-u32-be buf (fx+ p-pos 32))
                      (decode-u32-be buf (fx+ p-pos 36))))
             ((fx= op +frpc-op-expert-hint+)
              (when (fx< plen 18) (error "truncated expert-hint" plen))
              (let* ((layer (decode-u16-be buf p-pos))
                     (eid   (decode-u32-be buf (fx+ p-pos 2)))
                     (ep    (decode-u64-be buf (fx+ p-pos 6)))
                     (ml    (decode-u16-be buf (fx+ p-pos 14)))
                     (m-end (fx+ p-pos (fx+ 16 ml))))
                (when (fx> (fx+ m-end 2) end) (error "corrupt expert-hint model len" ml plen))
                (let* ((mid (utf8->string buf (fx+ p-pos 16) m-end))
                       (nl  (decode-u16-be buf m-end))
                       (n-end (fx+ m-end (fx+ 2 nl))))
                  (unless (fx= n-end end) (error "corrupt expert-hint node len" nl plen))
                  (vector mid layer eid aux ep (utf8->string buf (fx+ m-end 2) n-end)))))
             ((fx= op +frpc-op-reply-ok+)
              (unless (fx= plen 8) (error "bad reply-ok len" plen))
              (decode-u64-be buf p-pos))
             ((fx= op +frpc-op-reply-err+)
              (when (fx< plen 4) (error "truncated reply-err" plen))
              (let ((code (decode-u16-be buf p-pos))
                    (ml   (decode-u16-be buf (fx+ p-pos 2))))
                (unless (fx= (fx+ 4 ml) plen) (error "corrupt reply-err len" ml plen))
                (vector code (utf8->string buf (fx+ p-pos 4) end))))
             ((fx= op +frpc-op-shm-slab-desc-batch+)
              (when (fx< plen +shm-batch-hdr-bytes+) (error "truncated shm-desc-batch" plen))
              (let* ((rid (decode-u32-be buf p-pos))
                     (sid (decode-u32-be buf (fx+ p-pos 4)))
                     (cnt (decode-u16-be buf (fx+ p-pos 8)))
                     (want (fx+ +shm-batch-hdr-bytes+ (fx* cnt +shm-batch-entry-bytes+))))
                (when (or (fx<= cnt 0) (fx> cnt +shm-max-batch+) (not (fx= plen want)))
                  (error "corrupt shm-desc-batch len" cnt plen))
                (let ((out (make-u64vector (fx* cnt 4))))
                  (let lp ((i 0) (p (fx+ p-pos +shm-batch-hdr-bytes+)))
                    (when (fx< i cnt)
                      (let* ((k  (fx* i 4))
                             (sl (decode-u32-be buf (fx+ p 8)))
                             (bl (decode-u32-be buf (fx+ p 12))))
                        (u64vector-set! out k (decode-u64-be buf p))
                        (u64vector-set! out (fx+ k 1) (bitwise-ior (arithmetic-shift sl 32) bl))
                        (u64vector-set! out (fx+ k 2) (decode-u64-be buf (fx+ p 16)))
                        (u64vector-set! out (fx+ k 3) (decode-u32-be buf (fx+ p 24)))
                        (lp (fx+ i 1) (fx+ p +shm-batch-entry-bytes+)))))
                  (vector rid sid cnt out))))
             ((fx= op +frpc-op-offheap-lane-hello+)
              (when (fx< plen 48) (error "truncated offheap-hello" plen))
              (let* ((ep (decode-u64-be buf p-pos))
                     (hf (decode-u16-be buf (fx+ p-pos 8)))
                     (nl (decode-u16-be buf (fx+ p-pos 10)))
                     (np (decode-u16-be buf (fx+ p-pos 12)))
                     (hpos (fx+ p-pos (fx+ 46 (fx* np 2)))))
                (when (or (fx> np 16) (fx> (fx+ hpos 2) end))
                  (error "corrupt offheap-hello ports" np plen))
                (let ((hl (decode-u16-be buf hpos)))
                  (unless (fx= (fx+ hpos (fx+ 2 hl)) end)
                    (error "corrupt offheap-hello host len" hl plen))
                  (let ((nc (make-u8vector 32)))
                    (subu8vector-move! buf (fx+ p-pos 14) (fx+ p-pos 46) nc 0)
                    (let ((ports (let lp ((i 0) (p (fx+ p-pos 46)) (acc '()))
                                   (if (fx>= i np) (reverse acc)
                                       (lp (fx+ i 1) (fx+ p 2) (cons (decode-u16-be buf p) acc)))))
                          (host (if (fx= hl 0) "" (utf8->string buf (fx+ hpos 2) end))))
                      (vector ep hf nl nc ports host))))))
             ((fx= op +frpc-op-merkle-kv-probe+)
              (when (fx< plen +mkv-probe-hdr-bytes+)
                (error "truncated merkle-kv-probe" plen))
              (let* ((cnt  (decode-u32-be buf (fx+ p-pos 32)))
                     (kt   (decode-u64-be buf (fx+ p-pos 36)))
                     (pf   (decode-u16-be buf (fx+ p-pos 44)))
                     (sc   (decode-u16-be buf (fx+ p-pos 46)))
                     (want (fx+ +mkv-probe-hdr-bytes+ (fx* sc +mkv-probe-sample-bytes+))))
                (when (or (fx> sc +mkv-probe-max-samples+) (not (fx= plen want)))
                  (error "corrupt merkle-kv-probe len" sc plen))
                (let ((root (make-u8vector 32)))
                  (subu8vector-move! buf p-pos (fx+ p-pos 32) root 0)
                  (if (fx= sc 0)
                    (vector root cnt kt pf #f #f)
                    (let ((idxs (make-u32vector sc))
                          (sh   (make-u8vector (fx* sc 32))))
                      (let lp ((i 0) (p (fx+ p-pos +mkv-probe-hdr-bytes+)))
                        (when (fx< i sc)
                          (let ((h0 (fx* i 32)))
                            (u32vector-set! idxs i (decode-u32-be buf p))
                            (subu8vector-move! buf (fx+ p 4) (fx+ p 36) sh h0)
                            (lp (fx+ i 1) (fx+ p +mkv-probe-sample-bytes+)))))
                      (vector root cnt kt pf idxs sh))))))
             ((fx= op +frpc-op-steal-branch+)
              (unless (fx= plen +bs-wire-bytes+)
                (error "bad steal-branch len" plen))
              (let ((root (make-u8vector 32)))
                (subu8vector-move! buf (fx+ p-pos 56) (fx+ p-pos 88) root 0)
                (vector (decode-u64-be buf p-pos)
                        (decode-u64-be buf (fx+ p-pos 8))
                        (decode-u64-be buf (fx+ p-pos 16))
                        (decode-u64-be buf (fx+ p-pos 24))
                        (decode-u32-be buf (fx+ p-pos 32))
                        (decode-u32-be buf (fx+ p-pos 36))
                        (decode-u32-be buf (fx+ p-pos 40))
                        (decode-u32-be buf (fx+ p-pos 44))
                        (decode-u16-be buf (fx+ p-pos 48))
                        (decode-u16-be buf (fx+ p-pos 50))
                        (decode-u32-be buf (fx+ p-pos 52))
                        root
                        (decode-u64-be buf (fx+ p-pos 88)))))
             ((fx= op +frpc-op-flight-join+)
              (unless (fx= plen +sf-wire-bytes+)
                (error "bad flight-join len" plen))
              (let ((k32 (make-u8vector 32)))
                (subu8vector-move! buf p-pos (fx+ p-pos 32) k32 0)
                (vector k32
                        (decode-u64-be buf (fx+ p-pos 32))
                        (decode-u64-be buf (fx+ p-pos 40))
                        (decode-u64-be buf (fx+ p-pos 48))
                        (decode-u16-be buf (fx+ p-pos 56))
                        (decode-u16-be buf (fx+ p-pos 58))
                        (decode-u32-be buf (fx+ p-pos 60)))))
             ((fx= op +frpc-op-draft-graft+)
              (when (fx< plen +dg-hdr-bytes+) (error "truncated draft-graft" plen))
              (let ((nt (decode-u16-be buf (fx+ p-pos 28))))
                (when (or (fx> nt +dg-max-toks+)
                          (not (fx= plen (fx+ +dg-hdr-bytes+ (fx* nt 4)))))
                  (error "corrupt draft-graft len" nt plen))
                (let ((tv (make-u32vector nt)))
                  (let lp ((i 0) (p (fx+ p-pos +dg-hdr-bytes+)))
                    (when (fx< i nt)
                      (u32vector-set! tv i (decode-u32-be buf p))
                      (lp (fx+ i 1) (fx+ p 4))))
                  (vector (decode-u64-be buf p-pos) (decode-u64-be buf (fx+ p-pos 8))
                          (decode-u64-be buf (fx+ p-pos 16)) (decode-u16-be buf (fx+ p-pos 24))
                          (decode-u16-be buf (fx+ p-pos 26)) (decode-u16-be buf (fx+ p-pos 30)) tv))))
             (else (error "unknown fast-rpc opcode" op)))))
      (values aname (vector 'kont-fast-rpc peer-did op flags seqno payload)))))

;; Direct RX reader reusing actor-private `rpc-scratch` (4 KiB) for zero frame alloc.
(def (rx-read-fast-rpc-direct! (br : rx-buf-reader) (peer-did : :string)
                               (body-len : :fixnum) (rpc-scratch : :u8vector))
  (let ((buf (if (fx<= body-len (u8vector-length rpc-scratch))
               rpc-scratch
               (make-u8vector body-len))))
    (unless (rx-buf-read-exact-or-eof! br buf body-len)
      (error "unexpected EOF in fast-rpc frame" body-len))
    (decode-fast-rpc-body peer-did buf body-len 0)))
