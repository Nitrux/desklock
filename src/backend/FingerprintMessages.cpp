// SPDX-License-Identifier: BSD-3-Clause
#include "FingerprintMessages.h"
#include <QDir>
#include <QFile>
#include <QRegularExpression>
#include <QVector>
#include <QtEndian>
#include <cstring>

namespace {
QString sourceState(const QString &source)
{
    if (source == QStringLiteral("Failed to match fingerprint")) return QStringLiteral("mismatch");
    if (source == QStringLiteral("Verification timed out")) return QStringLiteral("timeout");
    if (source == QStringLiteral("An unexpected error happened during finger verification")) return QStringLiteral("error");
    if (source == QStringLiteral("Place your finger on the sensor") || source == QStringLiteral("Place your finger on the sensor.")) return QStringLiteral("scan");
    // Only recognize upstream fingerprint templates, never generic PAM prompts.
    static const QRegularExpression scan(QStringLiteral("^(Place your (finger|left (thumb|index finger|middle finger|ring finger|little finger)|right (thumb|index finger|middle finger|ring finger|little finger)) on (the fingerprint reader|%s)|Swipe your (finger|left (thumb|index finger|middle finger|ring finger|little finger)|right (thumb|index finger|middle finger|ring finger|little finger)) across (the fingerprint reader|%s))$"));
    if (scan.match(source).hasMatch()) return QStringLiteral("scan");
    if (source == QStringLiteral("Place your finger on the reader again") || source == QStringLiteral("Swipe your finger again")
        || source == QStringLiteral("Swipe was too short, try again") || source == QStringLiteral("Swipe was too fast, try again")
        || source == QStringLiteral("Finger scan was too fast, try again")) return QStringLiteral("retry");
    if (source == QStringLiteral("Your finger was not centered, try swiping your finger again")
        || source == QStringLiteral("Your finger was not centered, try touching the sensor again")) return QStringLiteral("center");
    if (source == QStringLiteral("Remove your finger, and try swiping your finger again")
        || source == QStringLiteral("Remove your finger, and try touching the sensor again")) return QStringLiteral("remove");
    return {};
}
struct Pattern { QRegularExpression expression; QString state; };
void addPattern(QVector<Pattern> &patterns, QString text, const QString &state)
{
    if (text.isEmpty() || state.isEmpty()) return;
    // The reader's device name can occur in localized printf templates.
    text = QRegularExpression::escape(text.simplified());
    text.replace(QStringLiteral("%1\\$s"), QStringLiteral(".+"));
    text.replace(QStringLiteral("%s"), QStringLiteral(".+"));
    patterns.append({QRegularExpression(QStringLiteral("\\A") + text + QStringLiteral("\\z")), state});
}
void readCatalog(const QString &path, QVector<Pattern> &patterns)
{
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly) || file.size() > 16 * 1024 * 1024) return;
    const QByteArray data = file.readAll();
    if (data.size() < 28) return;
    const bool little = qFromLittleEndian<quint32>(data.constData()) == 0x950412de;
    if (!little && qFromBigEndian<quint32>(data.constData()) != 0x950412de) return;
    const auto word = [&](quint64 offset) -> quint32 {
        if (offset + 4 > quint64(data.size())) return 0;
        return little ? qFromLittleEndian<quint32>(data.constData() + offset) : qFromBigEndian<quint32>(data.constData() + offset);
    };
    const quint32 count = word(8), originals = word(12), translations = word(16);
    if (quint64(originals) + quint64(count)*8 > quint64(data.size()) || quint64(translations) + quint64(count)*8 > quint64(data.size())) return;
    const auto entry = [&](quint64 table, quint32 i) -> QString {
        const quint32 length = word(table + quint64(i)*8), offset = word(table + quint64(i)*8 + 4);
        if (quint64(offset) + length > quint64(data.size())) return {};
        return QString::fromUtf8(data.constData()+offset, length);
    };
    for (quint32 i=0; i<count; ++i) {
        const QString state = sourceState(entry(originals, i));
        if (!state.isEmpty()) addPattern(patterns, entry(translations, i), state);
    }
}
const QVector<Pattern> &localizedPatterns()
{
    static const QVector<Pattern> patterns = [] {
        QVector<Pattern> result;
        for (const QString &base : {QStringLiteral("/usr/share/locale"), QStringLiteral("/usr/local/share/locale")}) {
            const QDir directory(base);
            for (const QString &locale : directory.entryList(QDir::Dirs | QDir::NoDotAndDotDot))
                readCatalog(directory.filePath(locale + QStringLiteral("/LC_MESSAGES/fprintd.mo")), result);
        }
        return result;
    }();
    return patterns;
}
}
QString FingerprintMessages::classify(const QString &message)
{
    const QString text = message.simplified();
    const QString state = sourceState(text);
    if (!state.isEmpty()) return state;
    // Match English device-name templates too, even without an English MO file.
    static const QRegularExpression device(QStringLiteral("^(Place|Swipe) your (finger|(?:left|right) (?:thumb|index finger|middle finger|ring finger|little finger)) (?:on|across) .+$"));
    if (device.match(text).hasMatch()) return QStringLiteral("scan");
    for (const Pattern &pattern : localizedPatterns())
        if (pattern.expression.match(text).hasMatch()) return pattern.state;
    return {};
}
