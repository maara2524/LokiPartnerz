<?php
/**
 * Expire subscriptions whose paid period has ended.
 *
 * Run from cron (CLI only):
 *   php /home/.../mobile_api/cron/expire_subscriptions.php
 *
 * Example crontab (run every 15 minutes):
 *   15,30,45,0 * * * * php /home/.../mobile_api/cron/expire_subscriptions.php >> /home/.../logs/expire.log 2>&1
 *
 * The same check also runs lazily in auth.php, claim_leads.php and
 * get_my_subscription.php, so claiming never depends on the cron job.
 */

if (PHP_SAPI !== 'cli') {
    http_response_code(403);
    echo "CLI only\n";
    exit(1);
}

date_default_timezone_set('Asia/Kolkata');

require __DIR__ . '/../../app/config/database.php';

try {
    $pdo = new PDO(
        'mysql:host=' . DB_HOST . ';dbname=' . DB_NAME . ';charset=utf8mb4',
        DB_USER,
        DB_PASS,
        [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION]
    );
    $pdo->exec("SET time_zone = '+05:30'");

    $pdo->beginTransaction();

    $expired = $pdo->prepare("
        UPDATE subscription_history
        SET status = 'expired'
        WHERE status = 'active' AND end_date <= NOW()
    ");
    $expired->execute();
    $expiredCount = $expired->rowCount();

    $demoted = $pdo->prepare("
        UPDATE users u
        SET u.status = 'inactive', u.level = 5
        WHERE u.role = 'artist'
          AND u.level <> 5
          AND EXISTS (
              SELECT 1 FROM subscription_history sh
              WHERE sh.user_id = u.id
                AND sh.status = 'expired'
                AND sh.end_date <= NOW()
          )
          AND NOT EXISTS (
              SELECT 1 FROM subscription_history active
              WHERE active.user_id = u.id
                AND active.status = 'active'
                AND active.end_date > NOW()
          )
    ");
    $demoted->execute();
    $demotedCount = $demoted->rowCount();

    $pdo->commit();

    echo sprintf(
        "[%s] expired subscriptions: %d, demoted artists: %d\n",
        date('Y-m-d H:i:s'),
        $expiredCount,
        $demotedCount
    );
} catch (Throwable $e) {
    if (isset($pdo) && $pdo->inTransaction()) {
        $pdo->rollBack();
    }
    fwrite(STDERR, '[' . date('Y-m-d H:i:s') . '] ' . $e->getMessage() . "\n");
    exit(1);
}
