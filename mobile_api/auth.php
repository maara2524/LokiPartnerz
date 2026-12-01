<?php

ob_start();

// Set JSON headers first
header('Content-Type: application/json');
header('Access-Control-Allow-Origin: *');
header('Access-Control-Allow-Methods: POST, OPTIONS');
header('Access-Control-Allow-Headers: Content-Type, Authorization');

// Handle preflight OPTIONS request
if ($_SERVER['REQUEST_METHOD'] === 'OPTIONS') {
    http_response_code(200);
    exit();
}

// Only allow POST requests
if ($_SERVER['REQUEST_METHOD'] !== 'POST') {
    http_response_code(405);
    echo json_encode(['error' => 'Method not allowed']);
    exit();
}

// Get JSON input
$input = file_get_contents('php://input');
$data = json_decode($input, true);

if (json_last_error() !== JSON_ERROR_NONE) {
    $data = null;
}

if (!is_array($data) || empty($data)) {
    $data = $_POST;
}

$username = $data['username'] ?? '';
$password = $data['password'] ?? '';

if (empty($username) || empty($password)) {
    http_response_code(400);
    echo json_encode(['error' => 'Username and password required']);
    exit();
}

try {
    // Direct database connection using BBM's config
    $config_file = __DIR__ . '/../app/config/database.php';
    
    if (!file_exists($config_file)) {
        throw new Exception('Database config not found');
    }
    
    include $config_file;
    
    // Create PDO connection directly
    $pdo = new PDO(
        "mysql:host=" . DB_HOST . ";dbname=" . DB_NAME . ";charset=utf8mb4",
        DB_USER,
        DB_PASS,
        [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION]
    );
    
    // Check user credentials
    $stmt = $pdo->prepare("
        SELECT u.*, ap.business_name
        FROM users u
        LEFT JOIN artist_profiles ap ON ap.user_id = u.id
        WHERE u.username = ?
    ");
    $stmt->execute([$username]);
    $user = $stmt->fetch(PDO::FETCH_ASSOC);

    if ($user && password_verify($password, $user['password_hash'])) {
        // Generate an unguessable API token for this session.
        $token = bin2hex(random_bytes(32));
        
        // Store token in database
        $stmt = $pdo->prepare("UPDATE users SET api_token = ?, token_expires = DATE_ADD(NOW(), INTERVAL 30 DAY) WHERE id = ?");
        $stmt->execute([$token, $user['id']]);

        // Refresh subscription state so an expired plan cannot keep an artist
        // logged in as active. Manually activated accounts without any
        // subscription_history row are left untouched.
        $effectiveStatus = (string)$user['status'];
        $effectiveLevel = (int)$user['level'];
        $subscriptionEndDate = null;
        $subscriptionPlanName = null;
        $hasActiveSubscription = false;

        if (($user['role'] ?? '') === 'artist') {
            $stmt = $pdo->prepare("
                SELECT sh.plan_name, sh.end_date, sp.artist_level
                FROM subscription_history sh
                LEFT JOIN subscription_plans sp ON sp.id = sh.plan_id
                WHERE sh.user_id = ?
                  AND sh.status = 'active'
                  AND sh.end_date > NOW()
                ORDER BY sh.start_date DESC, sh.id DESC
                LIMIT 1
            ");
            $stmt->execute([$user['id']]);
            $activeSubscription = $stmt->fetch(PDO::FETCH_ASSOC);

            if ($activeSubscription) {
                $hasActiveSubscription = true;
                $subscriptionEndDate = $activeSubscription['end_date'];
                $subscriptionPlanName = $activeSubscription['plan_name'];
                $effectiveStatus = 'active';
                $effectiveLevel = (int)($activeSubscription['artist_level'] ?: $effectiveLevel);

                if ((string)$user['status'] !== 'active' || (int)$user['level'] !== $effectiveLevel) {
                    $pdo->prepare("
                        UPDATE users SET status = 'active', level = ? WHERE id = ?
                    ")->execute([$effectiveLevel, $user['id']]);
                }
            } else {
                $stmt = $pdo->prepare("
                    SELECT id FROM subscription_history
                    WHERE user_id = ? AND status = 'active' AND end_date <= NOW()
                    LIMIT 1
                ");
                $stmt->execute([$user['id']]);

                if ($stmt->fetchColumn()) {
                    $pdo->prepare("
                        UPDATE subscription_history
                        SET status = 'expired'
                        WHERE user_id = ? AND status = 'active' AND end_date <= NOW()
                    ")->execute([$user['id']]);

                    $pdo->prepare("
                        UPDATE users SET status = 'inactive', level = 5 WHERE id = ?
                    ")->execute([$user['id']]);

                    $effectiveStatus = 'inactive';
                    $effectiveLevel = 5;
                }
            }
        }
        
        // Return success response
        if (ob_get_length()) {
            ob_clean();
        }

        echo json_encode([
            'success' => true,
            'token' => $token,
            'user' => [
                'id' => (int)$user['id'],
                'username' => $user['username'],
                'email' => $user['email'],
                'role' => $user['role'],
                'status' => $effectiveStatus,
                'level' => $effectiveLevel,
                'subscription_active' => $hasActiveSubscription,
                'subscription_end_date' => $subscriptionEndDate,
                'subscription_plan_name' => $subscriptionPlanName,
                'business_name' => $user['business_name'] ?? ''
            ]
        ]);
    } else {
        http_response_code(401);
        if (ob_get_length()) {
            ob_clean();
        }
        echo json_encode(['error' => 'Invalid credentials']);
    }
    
} catch (Throwable $e) {
    http_response_code(500);
    if (ob_get_length()) {
        ob_clean();
    }
    error_log('BBM auth failure: ' . $e->getMessage());
    echo json_encode(['error' => 'Authentication failed. Please try again.']);
}
?>
