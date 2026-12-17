;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Bit-30 Fast-Lane Control RPC Encoders
;;; (`runtime/emmu-kv/features/wire-frame-codec/fast-rpc-encode.ss`).

(import :std/string/utf8
        "./codec.ss"
        "./fast-rpc-wire.ss")

(declare (block) (standard-bindings) (extended-bindings))

(export +frpc-max-u16+
        +frpc-nonce-bytes+
        +frpc-offheap-max-ports+
        +frpc-offheap-max-host-bytes+
        +frpc-idwr-min-options+
        +frpc-idwr-max-options+
        +frpc-idwr-max-conf-milli+
        fast-rpc-opcode-known?
        fast-rpc-idwr-decide-bounds-valid?
        fast-rpc-encode-sealed?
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
        encode-fast-rpc-flight-join
        encode-fast-rpc-draft-graft
        encode-fast-rpc-idwr-decide)

(def +frpc-max-u16+                #xffff)
(def +frpc-nonce-bytes+            32)
(def +frpc-offheap-max-ports+      16)
(def +frpc-offheap-max-host-bytes+ 255)
(def +frpc-idwr-min-options+       2)
(def +frpc-idwr-max-options+       20)
(def +frpc-idwr-max-conf-milli+    1000)

;; Load-time immutable O(1) opcode registry for lock-free multicore validation.
(def +frpc-known-opcodes+
  (let ((ht (make-hash-table-eq)))
    (for-each
      (lambda (op) (hash-put! ht op #t))
      (list +frpc-op-health+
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
            +frpc-op-idwr-decide+))
    ht))

(def (fast-rpc-opcode-known? op) => :boolean
  (and (fixnum? op) (hash-ref +frpc-known-opcodes+ op #f) #t))

(def (fast-rpc-idwr-decide-bounds-valid? (num-options : :fixnum)
                                         (chosen-slot : :fixnum)
                                         (conf-milli : :fixnum)) => :boolean
  (and (fx>= num-options +frpc-idwr-min-options+)
       (fx<= num-options +frpc-idwr-max-options+)
       (fx>= chosen-slot 0)
       (fx< chosen-slot num-options)
       (fx>= conf-milli 0)
       (fx<= conf-milli +frpc-idwr-max-conf-milli+)))

(def (fast-rpc-encode-sealed?) => :boolean
  (and (fx= (hash-length +frpc-known-opcodes+) 16)
       (fast-rpc-opcode-known? +frpc-op-health+)
       (fast-rpc-opcode-known? +frpc-op-idwr-decide+)))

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
  ;; Single pre-allocation pass: validate string roots, convert UTF-8 once,
  ;; count entries, and compute exact payload length without redundant list walks.
  (let lp ((xs roots) (rev '()) (nr 0) (plen 2))
    (if (pair? xs)
      (let ((r (car xs)))
        (unless (string? r)
          (error "fact-retract root must be a string" r))
        (let* ((b (string->utf8 r))
               (l (u8vector-length b)))
          (when (fx> l +frpc-max-u16+)
            (error "fact-retract root exceeds u16" l))
          (let ((next-nr (fx+ nr 1)))
            (when (fx> next-nr +frpc-max-u16+)
              (error "fact-retract root count exceeds u16" next-nr))
            (lp (cdr xs) (cons b rev) next-nr (fx+ plen (fx+ 2 l))))))
      (let-values (((buf off) (%alloc-frpc-frame +frpc-op-fact-retract+ flags seqno
                                                 (if auto-abort? 1 0) actor-name plen)))
        (write-u16-be! buf off nr)
        (let wp ((bs (reverse rev)) (pos (fx+ off 2)))
          (unless (null? bs)
            (let* ((b (:- (car bs) :u8vector))
                   (l (u8vector-length b)))
              (write-u16-be! buf pos l)
              (when (fx> l 0) (subu8vector-move! b 0 l buf (fx+ pos 2)))
              (wp (cdr bs) (fx+ pos (fx+ 2 l))))))
        (cons 'framed buf)))))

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

(def (encode-fast-rpc-shm-desc-batch (actor-name : :string) (region-id : :fixnum)
                                     (stream-id : :fixnum) (count : :fixnum) entries-u64
                                     (seqno : :fixnum := 0) (flags : :fixnum := +frpc-flag-oneway+))
  (when (or (fx<= count 0) (fx> count +shm-max-batch+))
    (error "shm-desc-batch count out of range" count))
  (when (or (not (u64vector? entries-u64))
            (fx< (u64vector-length entries-u64) (fx* count 4)))
    (error "shm-desc-batch entries-u64 missing or too short" count))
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

(def (encode-fast-rpc-offheap-hello (actor-name : :string) rekey-epoch (hflags : :fixnum)
                                    (n-lanes : :fixnum) (nonce32 : :u8vector)
                                    (ports : :list := '()) (host-ip : :string := "")
                                    (seqno : :fixnum := 0) (frame-flags : :fixnum := +frpc-flag-req+))
  (unless (fx= (u8vector-length nonce32) +frpc-nonce-bytes+)
    (error "offheap-hello nonce must be 32 bytes" (u8vector-length nonce32)))
  (when (or (fx< n-lanes 0) (fx> n-lanes +frpc-max-u16+))
    (error "offheap-hello n-lanes out of u16 bounds" n-lanes))
  ;; Single pre-allocation pass counts ports and validates each u16 port bound.
  (let ((np (let lp ((xs ports) (cnt 0))
              (if (pair? xs)
                (let ((pt (car xs)))
                  (when (or (not (fixnum? pt)) (fx< pt 0) (fx> pt +frpc-max-u16+))
                    (error "offheap-hello port out of u16 bounds" pt))
                  (let ((next-cnt (fx+ cnt 1)))
                    (when (fx> next-cnt +frpc-offheap-max-ports+)
                      (error "offheap-hello ports/host out of bounds" next-cnt 0))
                    (lp (cdr xs) next-cnt)))
                cnt)))
        (hb (string->utf8 host-ip)))
    (let* ((hl (u8vector-length hb))
           (plen (fx+ 48 (fx+ (fx* np 2) hl))))
      (when (fx> hl +frpc-offheap-max-host-bytes+)
        (error "offheap-hello ports/host out of bounds" np hl))
      (let-values (((buf off) (%alloc-frpc-frame +frpc-op-offheap-lane-hello+ frame-flags seqno 0
                                                 actor-name plen)))
        (write-u64-be! buf off rekey-epoch)
        (write-u16-be! buf (fx+ off 8) hflags)
        (write-u16-be! buf (fx+ off 10) n-lanes)
        (write-u16-be! buf (fx+ off 12) np)
        (subu8vector-move! nonce32 0 +frpc-nonce-bytes+ buf (fx+ off 14))
        (let lp ((p (fx+ off 46)) (xs ports))
          (if (null? xs)
            (begin
              (write-u16-be! buf p hl)
              (when (fx> hl 0) (subu8vector-move! hb 0 hl buf (fx+ p 2))))
            (begin
              (write-u16-be! buf p (:- (car xs) :fixnum))
              (lp (fx+ p 2) (cdr xs)))))
        (cons 'framed buf)))))

(def (encode-fast-rpc-merkle-probe (actor-name : :string) (root32 : :u8vector)
                                   (count-or-match : :fixnum) kt
                                   (pflags : :fixnum := 0)
                                   (sample-idxs :? :t := #f)
                                   (sample-hashes :? :t := #f)
                                   (seqno : :fixnum := 0)
                                   (frame-flags : :fixnum := +frpc-flag-req+))
  (unless (fx= (u8vector-length root32) +frpc-nonce-bytes+)
    (error "merkle-probe root32 must be 32 bytes" (u8vector-length root32)))
  (when (and sample-idxs (not (u32vector? sample-idxs)))
    (error "merkle-probe sample-idxs must be a u32vector" sample-idxs))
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

(def (encode-fast-rpc-draft-graft (actor-name : :string) model-digest zone-mask fact-kt
                                  (quant-mode : :fixnum) (status : :fixnum) (max-w : :fixnum)
                                  toks-u32 (nt-opt : :fixnum := -1)
                                  (seqno : :fixnum := 0) (frame-flags : :fixnum := +frpc-flag-req+))
  (when (and toks-u32 (not (u32vector? toks-u32)))
    (error "draft-graft toks-u32 must be a u32vector" toks-u32))
  (let ((nt (if (fx< nt-opt 0) (if toks-u32 (u32vector-length toks-u32) 0) nt-opt)))
    (when (or (fx< nt 0) (fx> nt +dg-max-toks+))
      (error "draft-graft n_toks out of range" nt))
    (when (and (fx> nt 0)
               (or (not toks-u32)
                   (fx< (u32vector-length toks-u32) nt)))
      (error "draft-graft toks-u32 shorter than n_toks" nt))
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

;; IDWR Stage 2/3 Ensemble RPC (Bit-30 opcode 16, exact 24 B O(1) payload).
(def (encode-fast-rpc-idwr-decide (actor-name : :string) state-digest witness-u64
                                  (num-options : :fixnum) (chosen-slot : :fixnum)
                                  (conf-milli : :fixnum) (profile-slot : :fixnum)
                                  (seqno : :fixnum := 0) (frame-flags : :fixnum := +frpc-flag-req+))
  (unless (fast-rpc-idwr-decide-bounds-valid? num-options chosen-slot conf-milli)
    (error "idwr-decide bounds violated" num-options chosen-slot conf-milli))
  (let-values (((buf off) (%alloc-frpc-frame +frpc-op-idwr-decide+ frame-flags seqno 0
                                             actor-name +idwr-rpc-wire-bytes+)))
    (write-u64-be! buf off state-digest)
    (write-u64-be! buf (fx+ off 8) witness-u64)
    (write-u16-be! buf (fx+ off 16) num-options)
    (write-u16-be! buf (fx+ off 18) chosen-slot)
    (write-u16-be! buf (fx+ off 20) conf-milli)
    (write-u16-be! buf (fx+ off 22) profile-slot)
    (cons 'framed buf)))
