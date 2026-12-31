;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Network Address Isolation, Polymorphic Socket-Handle & Pure-Scheme
;;; Hermetic Stream / Buffered I/O Port (`std/contracts/host-transport-io-port.ss`).
;;;
;;; Re-exported transparently by `host-http-port-capability.ss`.
;;; Strictly ZERO `:std/net/http/server`, ZERO `:std/crypto/random`, ZERO C/FFI.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        :std/io
        :std/net/address)

(export
  Address
  host-transport-localhost4
  host-transport-ip4-address
  host-transport-inet-address
  host-transport-inet-address-port
  host-transport-string->address
  host-transport-address->string
  make-hermetic-stream-socket
  hermetic-stream-socket?
  make-hermetic-server-socket
  hermetic-server-socket?
  host-transport-socket-reader
  host-transport-socket-writer
  host-transport-server-socket-accept
  host-transport-server-socket-address
  host-transport-socket-close!
  make-hermetic-stream-reader
  hermetic-stream-reader?
  make-hermetic-stream-writer
  hermetic-stream-writer?
  hermetic-stream-writer-bytes
  hermetic-stream-writer-closed?
  make-hermetic-buffered-reader
  hermetic-buffered-reader?
  make-hermetic-buffered-writer
  hermetic-buffered-writer?
  hermetic-buffered-writer-bytes
  hermetic-buffered-writer-flushes
  host-transport-reader-read
  host-transport-writer-write
  host-transport-writer-close!
  host-transport-open-buffered-reader
  host-transport-open-buffered-writer
  host-transport-buffered-reader-peek-u8
  host-transport-buffered-reader-read-line-utf8
  host-transport-buffered-writer-write
  host-transport-buffered-writer-write-string-utf8
  host-transport-buffered-writer-flush!)

;; ── Network Address Isolation (`:std/net/address` sole port facade) ────────

(def host-transport-localhost4 localhost4)
(def (host-transport-ip4-address (u8 : :u8vector)) (IP4Address u8))
(def (host-transport-inet-address ip (port : :fixnum)) (InetAddress ip port))
(def (host-transport-inet-address-port addr) => :fixnum (:- (InetAddress-port addr) :fixnum))
(def (host-transport-string->address (s : :string)) (string->address s))
(def (host-transport-address->string addr) => :string (:- (address->string addr) :string))

;; ── Polymorphic Socket-Handle & Hermetic Virtual Socket Port ───────────────

(defstruct %hermetic-stream-socket (reader writer closed?-box) final: #t)
(defstruct %hermetic-server-socket (address accept-fn closed?-box) final: #t)

(def hermetic-stream-socket? %hermetic-stream-socket?)
(def hermetic-server-socket? %hermetic-server-socket?)

(def (make-hermetic-stream-socket reader writer)
  (make-%hermetic-stream-socket reader writer (make-atomic-box #f)))

(def (make-hermetic-server-socket address accept-fn)
  (make-%hermetic-server-socket address accept-fn (make-atomic-box #f)))

(def (host-transport-socket-reader sock)
  (if (%hermetic-stream-socket? sock) (%hermetic-stream-socket-reader sock) (StreamSocket-reader sock)))

(def (host-transport-socket-writer sock)
  (if (%hermetic-stream-socket? sock) (%hermetic-stream-socket-writer sock) (StreamSocket-writer sock)))

(def (host-transport-server-socket-accept srv)
  (if (%hermetic-server-socket? srv) ((%hermetic-server-socket-accept-fn srv)) (ServerSocket-accept srv)))

(def (host-transport-server-socket-address srv)
  (if (%hermetic-server-socket? srv) (%hermetic-server-socket-address srv) (ServerSocket-address srv)))

(def (host-transport-socket-close! sock) => :void
  (cond
    ((%hermetic-stream-socket? sock)
     (atomic-box-set! (%hermetic-stream-socket-closed?-box sock) #t (memory-order release)))
    ((%hermetic-server-socket? sock)
     (atomic-box-set! (%hermetic-server-socket-closed?-box sock) #t (memory-order release)))
    (else (Closer-close sock)))
  (void))

;; ── Pure-Scheme Hermetic Stream / Buffered I/O & 10 Polymorphic `:std/io` Ops

(defstruct %hermetic-stream-reader (buf pos-box closed?-box) final: #t)
(defstruct %hermetic-stream-writer (buf-box closed?-box) final: #t)
(defstruct %hermetic-buffered-reader (reader) final: #t)
(defstruct %hermetic-buffered-writer (writer flushes-box) final: #t)

(def hermetic-stream-reader? %hermetic-stream-reader?)
(def hermetic-stream-writer? %hermetic-stream-writer?)
(def hermetic-buffered-reader? %hermetic-buffered-reader?)
(def hermetic-buffered-writer? %hermetic-buffered-writer?)

(def (make-hermetic-stream-reader (data : :u8vector := (make-u8vector 0)))
  (def n  (u8vector-length data))
  (def cp (make-u8vector n 0))
  (when (fx> n 0) (subu8vector-move! data 0 n cp 0))
  (make-%hermetic-stream-reader cp (make-atomic-fxbox 0) (make-atomic-box #f)))

(def (make-hermetic-stream-writer)
  (make-%hermetic-stream-writer (make-atomic-box (make-u8vector 0)) (make-atomic-box #f)))

(def (hermetic-stream-writer-bytes wtr) => :u8vector
  (def src (:- (atomic-box-ref (%hermetic-stream-writer-buf-box wtr) (memory-order acquire)) :u8vector))
  (def n   (u8vector-length src))
  (def out (make-u8vector n 0))
  (when (fx> n 0) (subu8vector-move! src 0 n out 0))
  out)

(def (hermetic-stream-writer-closed? wtr) => :boolean
  (and (atomic-box-ref (%hermetic-stream-writer-closed?-box wtr) (memory-order acquire)) #t))

(def (make-hermetic-buffered-reader (rdr-or-bytes (make-u8vector 0)))
  (make-%hermetic-buffered-reader
    (if (%hermetic-stream-reader? rdr-or-bytes)
      rdr-or-bytes
      (make-hermetic-stream-reader (if (u8vector? rdr-or-bytes) rdr-or-bytes (make-u8vector 0))))))

(def (make-hermetic-buffered-writer (wtr #f))
  (make-%hermetic-buffered-writer
    (if (%hermetic-stream-writer? wtr) wtr (make-hermetic-stream-writer))
    (make-atomic-fxbox 0)))

(def (hermetic-buffered-writer-bytes bw) => :u8vector
  (hermetic-stream-writer-bytes (%hermetic-buffered-writer-writer bw)))

(def (hermetic-buffered-writer-flushes bw) => :fixnum
  (atomic-fxbox-ref (%hermetic-buffered-writer-flushes-box bw) (memory-order acquire)))

(def (%hermetic-reader-read-into! rdr (buf : :u8vector) (start : :fixnum) (end : :fixnum)) => :fixnum
  (def blen (u8vector-length buf))
  (def want (fx- end start))
  (if (or (fx< start 0) (fx> end blen) (fx<= want 0)
          (atomic-box-ref (%hermetic-stream-reader-closed?-box rdr) (memory-order acquire)))
    0
    (let ((src  (%hermetic-stream-reader-buf rdr))
          (pbox (%hermetic-stream-reader-pos-box rdr)))
      (def len (u8vector-length src))
      (let lp ()
        (let* ((pos   (atomic-fxbox-ref pbox (memory-order acquire)))
               (avail (fxmax 0 (fx- len pos)))
               (take  (fxmin want avail)))
          (if (fx<= take 0)
            0
            (if (fx= (atomic-fxbox-compare-and-swap! pbox pos (fx+ pos take) (memory-order acquire-release)) pos)
              (begin (subu8vector-move! src pos (fx+ pos take) buf start) take)
              (lp))))))))

(def (%hermetic-writer-append! wtr (buf : :u8vector) (start : :fixnum) (end : :fixnum)) => :fixnum
  (def blen (u8vector-length buf))
  (def n    (fx- end start))
  (if (or (fx< start 0) (fx> end blen) (fx<= n 0) (hermetic-stream-writer-closed? wtr))
    0
    (let lp ()
      (let* ((old  (:- (atomic-box-ref (%hermetic-stream-writer-buf-box wtr) (memory-order acquire)) :u8vector))
             (olen (u8vector-length old))
             (nxt  (make-u8vector (fx+ olen n) 0)))
        (when (fx> olen 0) (subu8vector-move! old 0 olen nxt 0))
        (subu8vector-move! buf start end nxt olen)
        (if (eq? (atomic-box-compare-and-swap! (%hermetic-stream-writer-buf-box wtr)
                                               old nxt (memory-order acquire-release))
                 old)
          n
          (lp))))))

(def (host-transport-reader-read rdr (buf : :u8vector) (start : :fixnum := 0) (end #f) (need : :fixnum := 0)) => :fixnum
  (def e (if (fixnum? end) (:- end :fixnum) (u8vector-length buf)))
  (if (%hermetic-stream-reader? rdr)
    (%hermetic-reader-read-into! rdr buf start e)
    (:- (Reader-read rdr buf start e need) :fixnum)))

(def (host-transport-writer-write wtr (buf : :u8vector) (start : :fixnum := 0) (end #f)) => :fixnum
  (def e (if (fixnum? end) (:- end :fixnum) (u8vector-length buf)))
  (if (%hermetic-stream-writer? wtr)
    (%hermetic-writer-append! wtr buf start e)
    (:- (Writer-write wtr buf start e) :fixnum)))

(def (host-transport-writer-close! wtr) => :void
  (if (%hermetic-stream-writer? wtr)
    (atomic-box-set! (%hermetic-stream-writer-closed?-box wtr) #t (memory-order release))
    (Writer-close wtr))
  (void))

(def (host-transport-open-buffered-reader rdr)
  (if (%hermetic-stream-reader? rdr) (make-hermetic-buffered-reader rdr) (open-buffered-reader rdr)))

(def (host-transport-open-buffered-writer wtr)
  (if (%hermetic-stream-writer? wtr) (make-hermetic-buffered-writer wtr) (open-buffered-writer wtr)))

(def (host-transport-buffered-reader-peek-u8 br)
  (if (%hermetic-buffered-reader? br)
    (let ((rdr (%hermetic-buffered-reader-reader br)))
      (if (atomic-box-ref (%hermetic-stream-reader-closed?-box rdr) (memory-order acquire))
        #!eof
        (let ((src (%hermetic-stream-reader-buf rdr))
              (pos (atomic-fxbox-ref (%hermetic-stream-reader-pos-box rdr) (memory-order acquire))))
          (if (fx< pos (u8vector-length src)) (u8vector-ref src pos) #!eof))))
    (BufferedReader-peek-u8 br)))

(def (host-transport-buffered-reader-read-line-utf8 br)
  (if (%hermetic-buffered-reader? br)
    (let ((rdr (%hermetic-buffered-reader-reader br)))
      (if (atomic-box-ref (%hermetic-stream-reader-closed?-box rdr) (memory-order acquire))
        #!eof
        (let ((src  (%hermetic-stream-reader-buf rdr))
              (pbox (%hermetic-stream-reader-pos-box rdr)))
          (def len (u8vector-length src))
          (let retry ()
            (let ((pos (atomic-fxbox-ref pbox (memory-order acquire))))
              (if (fx>= pos len)
                #!eof
                (let lp ((i pos))
                  (cond
                    ((fx>= i len)
                     (if (fx= (atomic-fxbox-compare-and-swap! pbox pos len (memory-order acquire-release)) pos)
                       (utf8->string (subu8vector src pos len))
                       (retry)))
                    ((fx= (u8vector-ref src i) 10)
                     (let ((line-end (if (and (fx> i pos) (fx= (u8vector-ref src (fx- i 1)) 13)) (fx- i 1) i)))
                       (if (fx= (atomic-fxbox-compare-and-swap! pbox pos (fx+ i 1) (memory-order acquire-release)) pos)
                         (utf8->string (subu8vector src pos line-end))
                         (retry))))
                    (else (lp (fx+ i 1)))))))))))
    (BufferedReader-read-line-utf8 br)))

(def (host-transport-buffered-writer-write bw (buf : :u8vector) (start : :fixnum := 0) (end #f)) => :fixnum
  (def e (if (fixnum? end) (:- end :fixnum) (u8vector-length buf)))
  (if (%hermetic-buffered-writer? bw)
    (%hermetic-writer-append! (%hermetic-buffered-writer-writer bw) buf start e)
    (:- (BufferedWriter-write bw buf start e) :fixnum)))

(def (host-transport-buffered-writer-write-string-utf8 bw (str : :string)) => :fixnum
  (if (%hermetic-buffered-writer? bw)
    (let ((u8 (string->utf8 str)))
      (%hermetic-writer-append! (%hermetic-buffered-writer-writer bw) u8 0 (u8vector-length u8)))
    (:- (BufferedWriter-write-string-utf8 bw str) :fixnum)))

(def (host-transport-buffered-writer-flush! bw) => :void
  (if (%hermetic-buffered-writer? bw)
    (atomic-fxbox-fetch-add! (%hermetic-buffered-writer-flushes-box bw) 1 (memory-order relaxed))
    (BufferedWriter-flush bw))
  (void))
