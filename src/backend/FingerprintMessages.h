// SPDX-License-Identifier: BSD-3-Clause
#pragma once
#include <QString>

namespace FingerprintMessages {
// Returns an empty string for messages not recognized as fingerprint instructions.
QString classify(const QString &message);
}
