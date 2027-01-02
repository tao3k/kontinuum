;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .@ object?)
        (only-in :clan/poo/type element?)
        (prefix-in :tao3k/kontinuum/server/wire/interface wire.))
(export wire-yuanxu-module-test)

(def wire-yuanxu-module-test
  (test-suite "Server.Wire Yuanxu POO Contract & Feature Refinement"
    (test-case "WireProto. inherits ShannonSourceChannelContractMixin. and refines all 3 wire features"
      (check (wire.wire-plane-admissible?) => #t)
      (check (element? wire.WireScopeType (.@ (.@ wire.Wire core) exports)) => #t)
      (check (wire.wire-enabled-features) => '(token-codec route-dispatch http-framework))
      (check (object? (.@ wire.WireWithFeatures. token-codec)) => #t)
      (check (object? (.@ wire.WireWithFeatures. route-dispatch)) => #t)
      (check (object? (.@ wire.WireWithFeatures. http-framework)) => #t)
      (check (wire.wire-status-admitted? 200) => #t)
      (check (wire.wire-status-admitted? 999) => #f))))
