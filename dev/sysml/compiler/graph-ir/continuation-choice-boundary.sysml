// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package ContinuationChoiceBoundary {
    private import ScalarValues::*;
    item def ChoiceQuery {
        attribute governedDomain : Integer; attribute controlFragment : Integer;
        attribute exitPort : Integer; attribute asksForEscape : Boolean;
        attribute choiceLaw : Integer; attribute exteriorCoverage : Integer;
        attribute boundaryKeys : Integer[0..*] ordered;
        doc /* A boundary key names one choice in one generation. Repeated uses
               share that key. POO binds structural rows in the governed Org,
               ASP and GQL view. A Profile can replace a local factor when the
               exterior gates agree on their row inputs. */
    }
    calc def MaySeal {
        in sourceSplitExact : Boolean; in boundaryUnique : Boolean; in removedKeysPrivate : Boolean;
        in allResidualKeysOnBoundary : Boolean; in leafWidth : Integer; in peakBucket : Integer;
        in boundaryWidth : Integer; in cap : Integer; return : Boolean;
        sourceSplitExact and boundaryUnique and removedKeysPrivate and allResidualKeysOnBoundary and
        leafWidth >= 0 and peakBucket >= 0 and boundaryWidth >= 0 and
        leafWidth <= cap and peakBucket <= cap and boundaryWidth <= cap
    }
}
