;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Modular HTTP/1.1 + RFC-8259 JSON + OpenAI Chat/SSE framing utilities
;;; for Kontinuum's native True-SMP inference server.

(import :kontinuum-substrate/ffi)

(export now-s
        now-ms
        string->json-object
        encode-to-vector
        decode-token-list
        string-contains?
        string-prefix?
        string-trim-ws
        string-trim-cr
        split-first-space
        json-escape
        hash-bytes-fnv1a
        read-http-request
        send-http-json
        send-sse-headers
        send-sse-chunk
        send-sse-done
        format-chat-prompt)

(def (now-s) (##current-time-point))
(def (now-ms) (inexact->exact (floor (* (now-s) 1000.0))))

;;; Self-contained RFC-8259 JSON reader (works across any Gerbil SMP toolchain build).
(def (string->json-object str)
  (let ((len (string-length str))
        (pos 0))
    (def (skip-ws!)
      (let loop ()
        (when (and (fx< pos len)
                   (let ((c (string-ref str pos)))
                     (or (char=? c #\space) (char=? c #\tab)
                         (char=? c #\newline) (char=? c #\return))))
          (set! pos (fx+ pos 1))
          (loop))))
    (def (read-str!)
      (set! pos (fx+ pos 1)) ;; skip opening quote
      (call-with-output-string
        (lambda (out)
          (let loop ()
            (when (fx< pos len)
              (let ((c (string-ref str pos)))
                (set! pos (fx+ pos 1))
                (cond
                 ((char=? c #\") (void))
                 ((and (char=? c #\\) (fx< pos len))
                  (let ((esc (string-ref str pos)))
                    (set! pos (fx+ pos 1))
                    (cond
                     ((char=? esc #\") (write-char #\" out))
                     ((char=? esc #\\) (write-char #\\ out))
                     ((char=? esc #\/) (write-char #\/ out))
                     ((char=? esc #\n) (write-char #\newline out))
                     ((char=? esc #\r) (write-char #\return out))
                     ((char=? esc #\t) (write-char #\tab out))
                     (else (write-char esc out))))
                  (loop))
                 (else
                  (write-char c out)
                  (loop)))))))))
    (def (read-val!)
      (skip-ws!)
      (if (fx>= pos len) #f
        (let ((c (string-ref str pos)))
          (cond
           ((char=? c #\") (read-str!))
           ((char=? c #\{)
            (set! pos (fx+ pos 1))
            (let ((ht (make-hash-table)))
              (skip-ws!)
              (if (and (fx< pos len) (char=? (string-ref str pos) #\}))
                (begin (set! pos (fx+ pos 1)) ht)
                (let loop ()
                  (skip-ws!)
                  (let ((k (read-str!)))
                    (skip-ws!)
                    (when (and (fx< pos len) (char=? (string-ref str pos) #\:))
                      (set! pos (fx+ pos 1)))
                    (let ((v (read-val!)))
                      (hash-put! ht k v))
                    (skip-ws!)
                    (cond
                     ((and (fx< pos len) (char=? (string-ref str pos) #\,))
                      (set! pos (fx+ pos 1))
                      (loop))
                     ((and (fx< pos len) (char=? (string-ref str pos) #\}))
                      (set! pos (fx+ pos 1))
                      ht)
                     (else ht)))))))
           ((char=? c #\[)
            (set! pos (fx+ pos 1))
            (skip-ws!)
            (if (and (fx< pos len) (char=? (string-ref str pos) #\]))
              (begin (set! pos (fx+ pos 1)) '())
              (let loop ((acc '()))
                (let ((v (read-val!)))
                  (skip-ws!)
                  (cond
                   ((and (fx< pos len) (char=? (string-ref str pos) #\,))
                    (set! pos (fx+ pos 1))
                    (loop (cons v acc)))
                   ((and (fx< pos len) (char=? (string-ref str pos) #\]))
                    (set! pos (fx+ pos 1))
                    (reverse (cons v acc)))
                   (else (reverse (cons v acc))))))))
           ((and (fx<= (fx+ pos 4) len) (string=? (substring str pos (fx+ pos 4)) "true"))
            (set! pos (fx+ pos 4)) #t)
           ((and (fx<= (fx+ pos 5) len) (string=? (substring str pos (fx+ pos 5)) "false"))
            (set! pos (fx+ pos 5)) #f)
           ((and (fx<= (fx+ pos 4) len) (string=? (substring str pos (fx+ pos 4)) "null"))
            (set! pos (fx+ pos 4)) #f)
           (else
            (let ((start pos))
              (let loop ()
                (when (and (fx< pos len)
                           (let ((ch (string-ref str pos)))
                             (or (char-numeric? ch) (char=? ch #\-) (char=? ch #\+)
                                 (char=? ch #\.) (char=? ch #\e) (char=? ch #\E))))
                  (set! pos (fx+ pos 1))
                  (loop)))
              (or (string->number (substring str start pos)) 0)))))))
    (read-val!)))

(def (encode-to-vector tok text)
  (let* ((n (c-kont-tok-encode-buf-len tok text))
         (v (make-vector n 0)))
    (let loop ((i 0))
      (when (fx< i n)
        (vector-set! v i (c-kont-tok-encode-buf-at tok i))
        (loop (fx+ i 1))))
    v))

(def (decode-token-list tok ids)
  (apply string-append (map (lambda (id) (c-kont-tok-decode-piece tok id)) ids)))

(def (string-contains? haystack needle)
  (let ((hl (string-length haystack))
        (nl (string-length needle)))
    (if (fx> nl hl) #f
      (let outer ((i 0))
        (cond
         ((fx> (fx+ i nl) hl) #f)
         ((string=? (substring haystack i (fx+ i nl)) needle) #t)
         (else (outer (fx+ i 1))))))))

(def (string-prefix? s pre)
  (and (fx>= (string-length s) (string-length pre))
       (string=? (substring s 0 (string-length pre)) pre)))

(def (string-trim-ws s)
  (let* ((n (string-length s))
         (lo (let l ((i 0))
               (if (and (fx< i n)
                        (let ((c (string-ref s i)))
                          (or (char=? c #\space) (char=? c #\tab) (char=? c #\return) (char=? c #\newline))))
                 (l (fx+ i 1))
                 i)))
         (hi (let r ((j n))
               (if (and (fx> j lo)
                        (let ((c (string-ref s (fx- j 1))))
                          (or (char=? c #\space) (char=? c #\tab) (char=? c #\return) (char=? c #\newline))))
                 (r (fx- j 1))
                 j))))
    (substring s lo hi)))

(def (string-trim-cr s)
  (let ((n (string-length s)))
    (if (and (fx> n 0) (char=? (string-ref s (fx- n 1)) #\return))
      (substring s 0 (fx- n 1))
      s)))

(def (split-first-space s)
  (let ((n (string-length s)))
    (let loop ((i 0))
      (cond
       ((fx>= i n) (values s ""))
       ((char=? (string-ref s i) #\space)
        (values (substring s 0 i) (substring s (fx+ i 1) n)))
       (else (loop (fx+ i 1)))))))

(def (json-escape s)
  (call-with-output-string
    (lambda (p)
      (write-char #\" p)
      (let ((n (string-length s)))
        (let loop ((i 0))
          (when (fx< i n)
            (let ((c (string-ref s i)))
              (cond
               ((char=? c #\") (display "\\\"" p))
               ((char=? c #\\) (display "\\\\" p))
               ((char=? c #\newline) (display "\\n" p))
               ((char=? c #\return) (display "\\r" p))
               ((char=? c #\tab) (display "\\t" p))
               (else (write-char c p))))
            (loop (fx+ i 1)))))
      (write-char #\" p))))

(def (hash-bytes-fnv1a vec)
  (let ((n (vector-length vec)))
    (let loop ((i 0) (h 1469598103934665603))
      (if (fx< i n)
        (loop (fx+ i 1)
              (bitwise-and (* (bitwise-xor h (vector-ref vec i)) 1099511628211)
                           #x7fffffffffffffff))
        h))))

(def (read-http-request port)
  (let ((req-line (read-line port)))
    (if (eof-object? req-line)
      (values #f #f "")
      (let* ((line (string-trim-cr req-line)))
        (let-values (((method rest) (split-first-space line)))
          (let-values (((path _ver) (split-first-space rest)))
            (let ((content-length 0))
              (let hloop ()
                (let ((hl (read-line port)))
                  (unless (or (eof-object? hl) (string=? (string-trim-cr hl) ""))
                    (let ((s (string-trim-cr hl)))
                      (when (or (string-prefix? s "Content-Length:")
                                (string-prefix? s "content-length:"))
                        (let ((num (string->number (string-trim-ws (substring s 15 (string-length s))))))
                          (when num (set! content-length num)))))
                    (hloop))))
              (let ((body (if (fx> content-length 0)
                            (let ((buf (make-string content-length)))
                              (let rloop ((got 0))
                                (if (fx< got content-length)
                                  (let ((ch (read-char port)))
                                    (if (eof-object? ch)
                                      (substring buf 0 got)
                                      (begin (string-set! buf got ch) (rloop (fx+ got 1)))))
                                  buf)))
                            "")))
                (values method path body)))))))))

(def (send-http-json port status-str json-body)
  (let ((len (string-length json-body)))
    (display (string-append "HTTP/1.1 " status-str "\r\n"
                            "Content-Type: application/json\r\n"
                            "Content-Length: " (number->string len) "\r\n"
                            "Connection: close\r\n\r\n"
                            json-body)
             port)
    (force-output port)))

(def (send-sse-headers port)
  (display (string-append "HTTP/1.1 200 OK\r\n"
                          "Content-Type: text/event-stream\r\n"
                          "Cache-Control: no-cache\r\n"
                          "Connection: close\r\n\r\n")
           port)
  (force-output port))

(def (send-sse-chunk port req-id piece)
  (display (string-append "data: {\"id\":" (json-escape req-id)
                          ",\"object\":\"chat.completion.chunk\",\"choices\":[{\"index\":0,\"delta\":{\"content\":"
                          (json-escape piece) "},\"finish_reason\":null}]}\n\n")
           port)
  (force-output port))

(def (send-sse-done port)
  (display "data: [DONE]\n\n" port)
  (force-output port))

(def (format-chat-prompt messages)
  (call-with-output-string
    (lambda (p)
      (for-each
        (lambda (m)
          (let ((role (or (and (hash-table? m) (hash-get m "role")) "user"))
                (content (or (and (hash-table? m) (hash-get m "content")) "")))
            (display "<|im_start|>" p)
            (display role p)
            (display "\n" p)
            (display content p)
            (display "<|im_end|>\n" p)))
        messages)
      (display "<|im_start|>assistant\n" p))))
