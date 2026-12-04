import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'config/api_config.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'meta_events.dart';
import 'main_shell.dart';
import 'package:permission_handler/permission_handler.dart';
import 'utils/notification_permission.dart';

class Level5SubscriptionPage extends StatefulWidget {
  const Level5SubscriptionPage({super.key});

  @override
  State<Level5SubscriptionPage> createState() => _Level5SubscriptionPageState();
}

class _Level5SubscriptionPageState extends State<Level5SubscriptionPage>
    with WidgetsBindingObserver {
  Razorpay? _razorpay;

  String? _razorpayOrderId;
  int? selectedPlanId;
  int? payableAmount;
  String? currency;
  late final InAppPurchase _inAppPurchase;
  StreamSubscription<List<PurchaseDetails>>? _purchaseSubscription;
  final Map<String, ProductDetails> _appleProducts = {};
  bool _storeKitLoading = false;
  bool _storeKitAvailable = false;
  String? _storeKitError;
  PurchaseDetails? _pendingApplePurchase;
  final Set<String> _appleVerificationsInProgress = {};

  List<dynamic> subscriptionPlans = [];
  Map<String, dynamic>? basicPlan;
  Map<String, dynamic>? trialPlan;
  Map<String, dynamic>? extendedPlan;
  Map<String, dynamic>? elitePlan;

  bool _isPaying = false;
  String? _applePurchaseStatus;
  Timer? _paymentTimeout;
  bool _eliteExpanded = false;
  bool _playVideoInline = false;

  String? _wistiaId;
  bool _videoLoading = true;
  bool _videoError = false;
  WebViewController? _videoController;
  bool _webViewLoaded = false;

  bool _notificationsEnabled = true;

  Map<String, dynamic> uiConfig = {};
  bool uiLoaded = false;

  bool get _canUseRazorpayCheckout =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  bool get _isIOS => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  static const String _subscriptionWebsiteUrl = "https://lpz.lokiwebvibe.com/";

  void _initializeVideoPlayer() {
    if (_videoController != null || _wistiaId == null) return;

    _videoController = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0x00000000))
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (_) {
            if (mounted) {
              setState(() {
                _webViewLoaded = true;
              });
            }
          },
        ),
      )
      ..loadRequest(
        Uri.parse(
          'https://fast.wistia.net/embed/iframe/$_wistiaId?videoFoam=true',
        ),
      );
  }

  List<String> getPlanPoints(String planKey) {
    List<String> points = [];

    int i = 1;

    while (true) {
      String key = "${planKey}_point_$i";

      if (uiConfig.containsKey(key)) {
        points.add(uiConfig[key]);
        i++;
      } else {
        break;
      }
    }

    return points;
  }

  Future<void> _checkNotificationPermission() async {
    final enabled = await areNotificationsEnabled();

    if (!mounted) return;

    setState(() {
      _notificationsEnabled = enabled;
    });
  }

  Future<void> fetchUIConfig() async {
    try {
      debugPrint("Debug : FETCH UI CONFIG CALLED");

      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString("auth_token");

      final url =
          "${ApiConfig.uiConfigEndpoint}?screen=subscription&token=$token";

      final res = await http.get(Uri.parse(url));

      debugPrint("Debug : STATUS => ${res.statusCode}");

      final data = jsonDecode(res.body);

      if (data["success"] == true) {
        setState(() {
          uiConfig = data["config"];
          uiLoaded = true;
        });
      }
    } catch (e) {
      debugPrint("Debug : UI CONFIG ERROR: $e");
    }
  }

  Future<void> _fetchSubscriptionVideo() async {
    try {
      setState(() {
        _videoLoading = false;
        _webViewLoaded = false;
      });
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString("auth_token");

      final response = await http.post(
        Uri.parse(ApiConfig.subscriptionIntroVideoEndpoint),
        headers: {"Content-Type": "application/json"},
        body: jsonEncode({"token": token}),
      );

      debugPrint("Debug : Video Response Status => $response");

      final data = jsonDecode(response.body);
      final wistiaId = data["video"]["wistia_id"];

      if (!mounted) return;

      setState(() {
        _wistiaId = wistiaId;
        _videoLoading = false;
      });
    } catch (e) {
      setState(() {
        _videoError = true;
        _videoLoading = false;
      });
    }
  }

  Future<void> fetchSubscriptionPlans() async {
    try {
      final response = await http.get(
        Uri.parse(ApiConfig.getSubscriptionPlansEndpoint),
      );

      final data = jsonDecode(response.body);

      if (data["plans"] != null && data["plans"] is List) {
        setState(() {
          subscriptionPlans = List<dynamic>.from(data["plans"]);
          for (var plan in data["plans"]) {
            if (plan["slug"] == "basic") {
              basicPlan = plan;
            } else if (plan["slug"] == "extended_basic") {
              extendedPlan = plan;
            } else if (plan["slug"] == "elite") {
              elitePlan = plan;
            } else if (plan["slug"] == "trial") {
              trialPlan = plan;
            }
          }
        });
        if (_isIOS) {
          await _loadAppleProducts();
        }
      }
    } catch (e) {
      debugPrint("Debug : fetchSubscriptionPlans error: $e");
      if (mounted && _isIOS) {
        setState(() {
          _storeKitError = "Subscription plans could not be loaded.";
        });
      }
    }
  }

  Future<void> _loadAppleProducts() async {
    final productIds = subscriptionPlans
        .whereType<Map<String, dynamic>>()
        .map((plan) => plan["apple_product_id"]?.toString() ?? "")
        .where((id) => id.isNotEmpty)
        .toSet();

    if (productIds.isEmpty) {
      if (mounted) {
        setState(() {
          _storeKitLoading = false;
          _storeKitError = "Plans are not configured in the App Store yet.";
        });
      }
      return;
    }

    if (mounted) {
      setState(() {
        _storeKitLoading = true;
        _storeKitError = null;
      });
    }

    try {
      final available = await _inAppPurchase.isAvailable();
      if (!available) {
        throw StateError("The App Store is unavailable on this device.");
      }

      final response = await _inAppPurchase.queryProductDetails(productIds);
      if (response.error != null) {
        throw StateError(response.error!.message);
      }
      if (response.productDetails.isEmpty) {
        throw StateError("No matching subscription products were found.");
      }

      if (!mounted) return;
      setState(() {
        _storeKitAvailable = true;
        _appleProducts
          ..clear()
          ..addEntries(
            response.productDetails.map(
              (product) => MapEntry(product.id, product),
            ),
          );
        _storeKitError = response.notFoundIDs.isEmpty
            ? null
            : "Some plans are not available in the App Store.";
      });
    } catch (error) {
      debugPrint("StoreKit product query failed: $error");
      if (mounted) {
        setState(() {
          _storeKitAvailable = false;
          _storeKitError = error.toString().replaceFirst("Bad state: ", "");
        });
      }
    } finally {
      if (mounted) {
        setState(() => _storeKitLoading = false);
      }
    }
  }

  Widget _planPrice(String planKey, Map<String, dynamic>? plan) {
    if (!_isIOS) return priceWithOffer(planKey);

    final productId = plan?["apple_product_id"]?.toString();
    final product = productId == null ? null : _appleProducts[productId];
    if (product != null) {
      return Text(
        product.price,
        style: const TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.bold,
          color: Colors.purpleAccent,
        ),
      );
    }

    return Text(
      _storeKitLoading ? "Loading App Store price..." : "Unavailable",
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 14, color: Colors.black54),
    );
  }

  String _planDuration(Map<String, dynamic>? plan, String configuredDuration) {
    if (!_isIOS) return configuredDuration;

    final durationDays = int.tryParse(plan?["duration_days"]?.toString() ?? "");
    if (durationDays == null || durationDays <= 0) return configuredDuration;
    return "$durationDays days of access";
  }

  bool _canBuyApplePlan(Map<String, dynamic>? plan) {
    final productId = plan?["apple_product_id"]?.toString();
    return !_isPaying &&
        _pendingApplePurchase == null &&
        _storeKitAvailable &&
        productId != null &&
        _appleProducts.containsKey(productId);
  }

  Future<void> _purchasePlan(Map<String, dynamic> plan) async {
    if (_isIOS) {
      await _buyApplePlan(plan);
    } else {
      await createRazorpayOrder(plan);
    }
  }

  Future<void> _buyApplePlan(Map<String, dynamic> plan) async {
    if (_isPaying) return;

    final productId = plan["apple_product_id"]?.toString();
    final product = productId == null ? null : _appleProducts[productId];
    if (product == null || !_storeKitAvailable) {
      _showErrorDialog(
        _storeKitError ??
            "This plan is not currently available in the App Store.",
      );
      return;
    }

    setState(() {
      _isPaying = true;
      _applePurchaseStatus = "Waiting for Apple...";
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      if ((prefs.getString("auth_token") ?? "").isEmpty) {
        throw StateError("Please sign in again before purchasing.");
      }

      final started = await _inAppPurchase.buyNonConsumable(
        purchaseParam: PurchaseParam(productDetails: product),
      );
      if (!started && mounted) {
        setState(() {
          _isPaying = false;
          _applePurchaseStatus = null;
        });
        _showErrorDialog(
          "The App Store could not start this purchase. Try again.",
        );
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isPaying = false;
        _applePurchaseStatus = null;
      });
      _showErrorDialog(error.toString().replaceFirst("Bad state: ", ""));
    }
  }

  Future<void> _handlePurchaseUpdates(List<PurchaseDetails> purchases) async {
    for (final purchase in purchases) {
      switch (purchase.status) {
        case PurchaseStatus.pending:
          if (mounted) {
            setState(() {
              _isPaying = true;
              _applePurchaseStatus = "Waiting for Apple...";
            });
          }
          break;
        case PurchaseStatus.purchased:
        case PurchaseStatus.restored:
          await _verifyApplePurchase(purchase);
          break;
        case PurchaseStatus.error:
          if (mounted) {
            setState(() {
              _isPaying = false;
              _applePurchaseStatus = null;
            });
            _showErrorDialog(
              purchase.error?.message ?? "The purchase could not be completed.",
            );
          }
          break;
        case PurchaseStatus.canceled:
          if (mounted) {
            setState(() {
              _isPaying = false;
              _applePurchaseStatus = null;
            });
          }
          break;
      }
    }
  }

  Future<void> _verifyApplePurchase(PurchaseDetails purchase) async {
    final verificationKey =
        purchase.purchaseID ??
        "${purchase.productID}:${purchase.transactionDate ?? ''}";
    if (!_appleVerificationsInProgress.add(verificationKey)) return;

    var retryable = true;
    String? terminalErrorCode;
    _pendingApplePurchase = purchase;
    if (mounted) {
      setState(() {
        _isPaying = true;
        _applePurchaseStatus = "Verifying purchase...";
      });
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString("auth_token");
      if (token == null || token.isEmpty) {
        throw StateError(
          "Sign in to the Loki Partnerz account for this purchase.",
        );
      }

      final response = await http
          .post(
            Uri.parse(ApiConfig.verifyApplePurchaseEndpoint),
            headers: {"Content-Type": "application/json"},
            body: jsonEncode({
              "token": token,
              "product_id": purchase.productID,
              "signed_transaction_info":
                  purchase.verificationData.serverVerificationData,
            }),
          )
          .timeout(const Duration(seconds: 30));

      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        throw StateError("The purchase verification response was invalid.");
      }
      if (response.statusCode != 200 || decoded["success"] != true) {
        final errorCode = decoded["error_code"]?.toString();
        if (errorCode == "INVALID_PRODUCT_TYPE") {
          if (purchase.pendingCompletePurchase) {
            await _inAppPurchase.completePurchase(purchase);
          }
          _pendingApplePurchase = null;
          retryable = false;
          terminalErrorCode = errorCode;
        }
        if (kDebugMode && _isIOS && errorCode == "MISSING_CERTIFICATE_CHAIN") {
          final plan = subscriptionPlans
              .whereType<Map<String, dynamic>>()
              .firstWhere(
                (item) =>
                    item["apple_product_id"]?.toString() == purchase.productID,
                orElse: () => <String, dynamic>{},
              );
          final level = int.tryParse(plan["artist_level"]?.toString() ?? "");
          if (level != null) {
            if (purchase.pendingCompletePurchase) {
              await _inAppPurchase.completePurchase(purchase);
            }
            await prefs.setInt("level", level);
            await prefs.setString("status", "active");
            _pendingApplePurchase = null;
            debugPrint(
              "DEBUG ONLY: Local StoreKit purchase simulated for the dashboard; "
              "no server entitlement was created.",
            );
            if (!mounted) return;
            Navigator.pushReplacement(
              context,
              MaterialPageRoute(builder: (_) => const MainShell()),
            );
            return;
          }
        }
        if (response.statusCode == 409 &&
            const {
              "TRANSACTION_EXPIRED",
              "TRANSACTION_REVOKED",
              "TRANSACTION_ALREADY_LINKED",
            }.contains(errorCode) &&
            purchase.pendingCompletePurchase) {
          await _inAppPurchase.completePurchase(purchase);
          _pendingApplePurchase = null;
          retryable = false;
        }
        throw StateError(
          "${decoded["message"]?.toString() ?? "Apple could not verify this purchase. Please contact support."}"
          "${errorCode == null ? "" : " ($errorCode)"}",
        );
      }

      final hasActiveSubscription = decoded["has_active_subscription"];
      if (hasActiveSubscription is! bool) {
        throw StateError("The server returned an invalid subscription status.");
      }
      if (!hasActiveSubscription) {
        if (purchase.pendingCompletePurchase) {
          await _inAppPurchase.completePurchase(purchase);
        }
        _pendingApplePurchase = null;
        if (mounted) {
          setState(() {
            _isPaying = false;
            _applePurchaseStatus = null;
          });
          _showErrorDialog(
            "This purchase has already ended. Choose a plan to activate access again.",
          );
        }
        return;
      }

      final level = int.tryParse(decoded["level"]?.toString() ?? "");
      if (level != null) await prefs.setInt("level", level);
      final status = decoded["status"]?.toString();
      if (status != null) await prefs.setString("status", status);

      if (purchase.pendingCompletePurchase) {
        await _inAppPurchase.completePurchase(purchase);
      }

      _pendingApplePurchase = null;
      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const MainShell()),
      );
    } catch (error) {
      debugPrint("StoreKit transaction verification failed: $error");
      if (!mounted) return;
      final message = terminalErrorCode == "INVALID_PRODUCT_TYPE"
          ? "${error.toString().replaceFirst("Bad state: ", "")}\n\n"
                "This invalid transaction was closed without granting access. "
                "Choose one of the new Non-Renewing Subscription plans."
          : "${error.toString().replaceFirst("Bad state: ", "")}\n\n"
                "Your purchase has not been acknowledged by the server yet. "
                "Please retry verification; do not purchase this plan again.";
      setState(() {
        _isPaying = false;
        _applePurchaseStatus = null;
      });
      _showErrorDialog(
        message,
        onRetry: retryable
            ? () {
                _verifyApplePurchase(purchase);
              }
            : null,
      );
    } finally {
      _appleVerificationsInProgress.remove(verificationKey);
    }
  }

  Future<void> _restoreAppleAccount() async {
    if (_isPaying) return;
    setState(() => _isPaying = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString("auth_token");
      if (token == null || token.isEmpty) {
        throw StateError(
          "Sign in to the Loki Partnerz account you used before.",
        );
      }

      final response = await http
          .post(
            Uri.parse(ApiConfig.mySubscriptionEndpoint),
            headers: {"Content-Type": "application/json"},
            body: jsonEncode({"token": token}),
          )
          .timeout(const Duration(seconds: 20));
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic> ||
          response.statusCode != 200 ||
          decoded["success"] != true) {
        throw StateError(
          decoded is Map<String, dynamic>
              ? decoded["error"]?.toString() ??
                    "Your account access could not be checked."
              : "The server returned an invalid response.",
        );
      }

      final hasActiveSubscription = decoded["has_active_subscription"] == true;
      final user = decoded["user"];
      if (user is Map<String, dynamic>) {
        final level = int.tryParse(user["level"]?.toString() ?? "");
        if (level != null) await prefs.setInt("level", level);
        final status = user["status"]?.toString();
        if (status != null) await prefs.setString("status", status);
      }

      if (!mounted) return;
      if (hasActiveSubscription) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const MainShell()),
        );
      } else {
        setState(() => _isPaying = false);
        _showDialog(
          title: "No active access found",
          message:
              "Sign in with the Loki Partnerz account used for the purchase, or choose a plan to continue.",
        );
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _isPaying = false);
      _showErrorDialog(error.toString().replaceFirst("Bad state: ", ""));
    }
  }

  Future<void> _openNotificationSettings() async {
    await openAppSettings();
  }

  @override
  void initState() {
    super.initState();

    if (_isIOS) {
      _inAppPurchase = InAppPurchase.instance;
      _purchaseSubscription = _inAppPurchase.purchaseStream.listen(
        _handlePurchaseUpdates,
        onError: (Object error) {
          debugPrint("StoreKit purchase stream error: $error");
          if (mounted) {
            setState(() => _isPaying = false);
            _showErrorDialog(
              "The App Store could not report the purchase status.",
            );
          }
        },
      );
    }
    fetchSubscriptionPlans();
    _fetchSubscriptionVideo();

    fetchUIConfig();
    _checkNotificationPermission();
    // _fireRegistrationEventIfNeeded();
    WidgetsBinding.instance.addObserver(this);

    if (_canUseRazorpayCheckout) {
      _razorpay = Razorpay();
      _razorpay!.on(Razorpay.EVENT_PAYMENT_SUCCESS, _handlePaymentSuccess);
      _razorpay!.on(Razorpay.EVENT_PAYMENT_ERROR, _handlePaymentError);
      _razorpay!.on(Razorpay.EVENT_EXTERNAL_WALLET, _handleExternalWallet);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _paymentTimeout?.cancel();
    _purchaseSubscription?.cancel();
    _razorpay?.clear();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkNotificationPermission();
    }
  }

  Future<void> createRazorpayOrder(Map<String, dynamic> plan) async {
    if (_isIOS) {
      await _buyApplePlan(plan);
      return;
    }

    if (!_canUseRazorpayCheckout) {
      await _openSubscriptionWebsite();
      return;
    }

    if (_isPaying) return;
    _isPaying = true;

    try {
      final prefs = await SharedPreferences.getInstance();
      final userId = prefs.getInt("user_id");

      selectedPlanId = plan["id"];

      final response = await http.post(
        Uri.parse(ApiConfig.createRazorpayOrderEndpoint),
        headers: {"Content-Type": "application/json"},
        body: jsonEncode({"user_id": userId, "plan_id": selectedPlanId}),
      );

      final data = jsonDecode(response.body);

      if (data["success"] == true) {
        _razorpayOrderId = data["order_id"];
        payableAmount = data["amount"];
        currency = data["currency"];

        openRazorpayCheckout();
      }
    } finally {
      _isPaying = false;
    }
  }

  void openRazorpayCheckout() {
    if (!_canUseRazorpayCheckout || _razorpay == null) {
      return;
    }

    var options = {
      'key': 'rzp_live_U3UdJKkW8qgl1f',
      'order_id': _razorpayOrderId,
      'amount': payableAmount,
      'currency': currency,
      'name': 'Loki Web Vibe',
      'theme': {'color': '#3399cc'},
    };

    _paymentTimeout = Timer(const Duration(minutes: 5), () {
      _showDialog(
        title: "Payment Pending",
        message:
            "If amount was deducted, your plan will be activated automatically. Otherwise, please try again.",
      );
    });

    _razorpay!.open(options);
  }

  Future<void> _openSubscriptionWebsite() async {
    await launchUrl(
      Uri.parse(_subscriptionWebsiteUrl),
      mode: LaunchMode.externalApplication,
    );
  }

  Future<void> _contactSupport() async {
    final uri = Uri(
      scheme: 'mailto',
      path: ApiConfig.supportEmail,
      queryParameters: {'subject': 'Loki Partnerz iOS app - subscription help'},
    );

    try {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);

      if (!opened && mounted) {
        _showDialog(
          title: "Contact Support",
          message:
              "Please email ${ApiConfig.supportEmail} and our team will help you with your subscription.",
        );
      }
    } catch (_) {
      if (!mounted) return;
      _showDialog(
        title: "Contact Support",
        message:
            "Please email ${ApiConfig.supportEmail} and our team will help you with your subscription.",
      );
    }
  }

  void _showErrorDialog(String message, {VoidCallback? onRetry}) {
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text("Payment Error"),
        content: Text(message),
        actions: [
          if (onRetry != null)
            TextButton(
              onPressed: () {
                Navigator.pop(dialogContext);
                onRetry();
              },
              child: const Text("Retry verification"),
            ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text("OK"),
          ),
        ],
      ),
    );
  }

  Future<void> _handlePaymentSuccess(PaymentSuccessResponse response) async {
    _paymentTimeout?.cancel();

    try {
      final prefs = await SharedPreferences.getInstance();
      final userId = prefs.getInt("user_id");

      if (userId == null) {
        debugPrint("Debug : ERROR: user_id is null");

        if (!mounted) return;
        _showErrorDialog("User not found. Please login again.");
        return;
      }

      if (selectedPlanId == null) {
        debugPrint("Debug : ERROR: selectedPlanId is null");

        if (!mounted) return;
        _showErrorDialog("Plan not selected properly.");
        return;
      }

      debugPrint("Debug : Sending Payment Verification...");
      debugPrint("Debug : UserID: $userId");
      debugPrint("Debug : PlanID: $selectedPlanId");

      final verifyResponse = await http.post(
        Uri.parse(ApiConfig.confirmRazorpayPaymentEndpoint),
        headers: {"Content-Type": "application/json"},
        body: jsonEncode({
          "user_id": userId,
          "plan_id": selectedPlanId,
          "razorpay_payment_id": response.paymentId,
          "razorpay_order_id": response.orderId,
          "razorpay_signature": response.signature,
        }),
      );

      debugPrint("Debug : HTTP Status: ${verifyResponse.statusCode}");

      Map<String, dynamic> result;

      try {
        result = jsonDecode(verifyResponse.body);
      } catch (e) {
        debugPrint("Debug : JSON PARSE ERROR: $e");

        if (!mounted) return;
        _showErrorDialog("Invalid server response");
        return;
      }

      if (!mounted) return;

      // SUCCESS CASE
      final bool isTrialPlan = selectedPlanId == 5;

      if (result["success"] == true) {
        debugPrint("Debug : Payment Verified Successfully");

        if (isTrialPlan) {
          await facebookAppEvents.logEvent(
            name: 'trial_plan_subscribed',
            parameters: {
              'plan_id': selectedPlanId ?? "",
              'plan_type': 'trial',
              'trial_days': 7,
            },
          );
        } else {
          await facebookAppEvents.logSubscribe(
            price: (payableAmount ?? 0) / 100,
            currency: currency ?? "INR",
            orderId: response.orderId ?? "",
          );

          await facebookAppEvents.logEvent(
            name: 'premium_subscription',
            parameters: {
              'plan_id': selectedPlanId ?? "",
              'payment_id': response.paymentId ?? "",
              'order_id': response.orderId ?? "",
              'amount': (payableAmount ?? 0) / 100,
              'currency': currency ?? "INR",
            },
          );
        }

        if (!mounted) return;
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const MainShell()),
        );

        return;
      }

      // FAILURE CASE (Handled cleanly)
      final errorCode = result["error_code"] ?? "UNKNOWN_ERROR";
      final message = result["message"] ?? "Something went wrong";

      debugPrint("Debug : Payment Failed");
      debugPrint("Debug : Error Code: $errorCode");
      debugPrint("Debug : Message: $message");

      _showErrorDialog(message);
    } catch (e, stackTrace) {
      debugPrint("Debug : EXCEPTION OCCURRED: $e");
      debugPrint("Debug : STACKTRACE: $stackTrace");

      if (!mounted) return;
      _showErrorDialog("Something went wrong. Please try again.");
    }
  }

  void _handlePaymentError(PaymentFailureResponse response) {
    _paymentTimeout?.cancel();

    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text("Payment Failed"),
        content: Text("Payment could not be completed"),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text("OK"),
          ),
        ],
      ),
    );
  }

  void _handleExternalWallet(ExternalWalletResponse response) {
    _showDialog(
      title: "External Wallet Selected",
      message: response.walletName ?? "",
    );
  }

  void _showDialog({required String title, required String message}) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text("OK"),
          ),
        ],
      ),
    );
  }

  // Future<void> _fireRegistrationEventIfNeeded() async {
  //   final prefs = await SharedPreferences.getInstance();

  //   // Get logged-in user ID
  //   final int? userId = prefs.getInt("user_id");

  //   if (userId == null) {
  //     // Safety check: user not logged in
  //     return;
  //   }

  //   // Create user-specific key
  //   final String eventKey = "registration_event_sent_$userId";

  //   final bool alreadySent = prefs.getBool(eventKey) ?? false;

  //   if (!alreadySent) {
  //     debugPrint("META DEBUG: Firing CompleteRegistration for user $userId");

  //     facebookAppEvents.logEvent(name: 'CompleteRegistration');

  //     debugPrint("META DEBUG: Firied CompleteRegistration for user $userId");

  //     // Mark event as sent
  //     await prefs.setBool(eventKey, true);
  //   } else {
  //     debugPrint(
  //       "META DEBUG: Registration event already sent for user $userId",
  //     );
  //   }
  // }

  // temp whatsapp plan message opener
  Future<void> openWhatsAppPlan(String planKey) async {
    String phone = getWhatsappPhone(planKey);
    String message = getWhatsappMessage(planKey);

    final encodedMessage = Uri.encodeComponent(message);

    final Uri whatsappUrl = Uri.parse(
      "https://wa.me/$phone?text=$encodedMessage",
    );
    try {
      await launchUrl(whatsappUrl, mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint("Debug : Failed to open WhatsApp: $e");
      throw Exception("Could not launch WhatsApp. Please try again.");
    }
  }

  // Call backend to create order and return payment URL
  // Future<String?> createPaymentOrder(String planName, int amount) async {
  //   try {
  //     final prefs = await SharedPreferences.getInstance();
  //     final userId = prefs.getInt("user_id")?.toString() ?? '';

  //     final Uri url = Uri.parse(ApiConfig.createOrderEndpoint);

  //     final response = await http.post(
  //       url,
  //       headers: {'Content-Type': 'application/json'},
  //       body: jsonEncode({
  //         'planName': planName,
  //         'amount': amount,
  //         'userId': userId,
  //       }),
  //     );

  //     debugPrint('Create Order Response: ${response.body}');
  //     if (response.statusCode == 200) {
  //       final data = jsonDecode(response.body);
  //       return data['paymentUrl'];
  //     } else {
  //       debugPrint('Failed to create order: ${response.body}');
  //       return null;
  //     }
  //   } catch (e) {
  //     debugPrint('Error creating order: $e');
  //     return null;
  //   }
  // }

  // Open PhonePe payment in external browser
  // Future<void> openPayment(String paymentUrl) async {
  //   try {
  //     await launchUrl(
  //       Uri.parse(paymentUrl),
  //       mode: LaunchMode.externalApplication,
  //     );
  //   } catch (e) {
  //     debugPrint('Error launching payment URL: $e');
  //   }
  // }

  String getWhatsappPhone(String planKey) {
    return uiConfig["${planKey}_whatsapp_phone"] ?? "";
  }

  String getWhatsappMessage(String planKey) {
    return uiConfig["${planKey}_whatsapp_message"] ?? "";
  }

  Widget _inlineWistiaPlayer() {
    if (_videoController == null) {
      return const Center(child: CircularProgressIndicator());
    }

    return Stack(
      alignment: Alignment.center,
      children: [
        WebViewWidget(controller: _videoController!),

        if (!_webViewLoaded) const CircularProgressIndicator(),
      ],
    );
  }

  Widget _inlineVideoCard() {
    if (_videoLoading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    if (_videoError || _wistiaId == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Text(
          "Video unavailable",
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.black54),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: AspectRatio(
            aspectRatio: 16 / 9,

            child: !_playVideoInline
                ? Material(
                    color: Colors.black.withValues(alpha: 0.35),
                    child: InkWell(
                      onTap: () {
                        _initializeVideoPlayer();

                        setState(() {
                          _playVideoInline = true;
                        });
                      },
                      child: const Center(
                        child: Icon(
                          Icons.play_circle_fill,
                          color: Colors.white,
                          size: 70,
                        ),
                      ),
                    ),
                  )
                : _inlineWistiaPlayer(),
          ),
        ),
      ],
    );
  }

  Widget _commonActionCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    bool outlined = false,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: outlined ? Colors.white : Colors.purpleAccent,
          borderRadius: BorderRadius.circular(18),
          border: outlined
              ? Border.all(color: Colors.purpleAccent, width: 2)
              : null,
          boxShadow: const [
            BoxShadow(
              color: Colors.black12,
              blurRadius: 6,
              offset: Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          children: [
            Icon(
              icon,
              color: outlined ? Colors.purpleAccent : Colors.white,
              size: 28,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: outlined ? Colors.purpleAccent : Colors.white,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 13,
                      color: outlined ? Colors.black54 : Colors.white70,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.arrow_forward_ios,
              size: 16,
              color: outlined ? Colors.purpleAccent : Colors.white,
            ),
          ],
        ),
      ),
    );
  }

  // Process payment using backend order and webhook
  Widget _buildStatCard(String value, String label) {
    return Container(
      width: 100,
      padding: const EdgeInsets.all(12),
      margin: const EdgeInsets.symmetric(vertical: 5),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(15),
        boxShadow: const [
          BoxShadow(color: Colors.black12, blurRadius: 6, offset: Offset(0, 4)),
        ],
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            value,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: Colors.pinkAccent,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),
          Text(
            label,
            style: const TextStyle(fontSize: 13, color: Colors.black87),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _eliteFeatureSection({
    required IconData icon,
    required String title,
    required List<String> points,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, color: Colors.pinkAccent, size: 20),
            const SizedBox(width: 6),
            Text(
              title,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ...points.map(
          (p) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.check_circle, color: Colors.green, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    p,
                    style: const TextStyle(fontSize: 13, height: 1.4),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPlanCard({
    required String title,
    Widget? priceWidget,
    required String duration,
    required List<String> points,
    required String buttonText,
    bool popular = false,
    bool isElite = false,
    VoidCallback? onTap,
  }) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: const [
          BoxShadow(color: Colors.black12, blurRadius: 6, offset: Offset(0, 4)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (popular)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.yellow[700],
                borderRadius: BorderRadius.circular(20),
              ),
              child: const Text(
                "Most Popular",
                style: TextStyle(
                  color: Colors.black,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),

          const SizedBox(height: 10),

          Text(
            title,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: Colors.purpleAccent,
            ),
            textAlign: TextAlign.center,
          ),

          const SizedBox(height: 16),

          if (isElite) ...[
            const Text(
              "₹24,999",
              style: TextStyle(
                fontSize: 32,
                fontWeight: FontWeight.bold,
                color: Colors.purpleAccent,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              "per month",
              style: TextStyle(fontSize: 14, color: Colors.black54),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: const [
                Icon(Icons.flash_on, color: Colors.orange, size: 18),
                SizedBox(width: 6),
                Text(
                  "Minimum 3-month commitment required",
                  style: TextStyle(color: Colors.orange),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // ---------- EXPAND / COLLAPSE BUTTON ----------
            TextButton.icon(
              onPressed: () {
                setState(() {
                  _eliteExpanded = !_eliteExpanded;
                });
              },
              icon: Icon(
                _eliteExpanded
                    ? Icons.keyboard_arrow_up
                    : Icons.keyboard_arrow_down,
              ),
              label: Text(
                _eliteExpanded ? "Hide plan details" : "View plan details",
              ),
            ),

            // ---------- ANIMATED CONTENT ----------
            AnimatedCrossFade(
              duration: const Duration(milliseconds: 300),
              crossFadeState: _eliteExpanded
                  ? CrossFadeState.showSecond
                  : CrossFadeState.showFirst,
              firstChild: const SizedBox.shrink(),
              secondChild: Padding(
                padding: const EdgeInsets.only(top: 12),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final bool isMobile = constraints.maxWidth < 600;

                    return isMobile
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _eliteFeatureSection(
                                icon: Icons.campaign,
                                title: "Campaign Management",
                                points: [
                                  "Complete 14-step system",
                                  "High-converting ad creatives",
                                  "Branding and content strategy",
                                  "Business portfolio setup",
                                  "Competitor analysis",
                                  "Meta ad campaign setup",
                                  "Targeted local campaigns",
                                ],
                              ),
                              const Divider(height: 30),
                              _eliteFeatureSection(
                                icon: Icons.rocket_launch,
                                title: "Advanced Features",
                                points: [
                                  "Advanced lead filtering",
                                  "Automated follow-up system",
                                  "Full technical support",
                                  "Monthly optimization",
                                  "Unlimited campaigns",
                                  "Dedicated account manager",
                                  "Your ad budget included",
                                ],
                              ),
                            ],
                          )
                        : Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: _eliteFeatureSection(
                                  icon: Icons.campaign,
                                  title: "Campaign Management",
                                  points: [
                                    "Complete 14-step system",
                                    "High-converting ad creatives",
                                    "Branding and content strategy",
                                    "Business portfolio setup",
                                    "Competitor analysis",
                                    "Meta ad campaign setup",
                                    "Targeted local campaigns",
                                  ],
                                ),
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: _eliteFeatureSection(
                                  icon: Icons.rocket_launch,
                                  title: "Advanced Features",
                                  points: [
                                    "Advanced lead filtering",
                                    "Automated follow-up system",
                                    "Full technical support",
                                    "Monthly optimization",
                                    "Unlimited campaigns",
                                    "Dedicated account manager",
                                    "Your ad budget included",
                                  ],
                                ),
                              ),
                            ],
                          );
                  },
                ),
              ),
            ),
          ]
          // ================= BASIC & EXTENDED =================
          else ...[
            // Text(
            //   price,
            //   style: const TextStyle(
            //     fontSize: 24,
            //     fontWeight: FontWeight.bold,
            //     color: Colors.purpleAccent,
            //   ),
            // ),
            priceWidget ?? const SizedBox(),
            const SizedBox(height: 5),
            Text(
              duration,
              style: const TextStyle(fontSize: 14, color: Colors.black54),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 15),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: points
                  .map(
                    (p) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.check_circle,
                            color: Colors.pinkAccent,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(child: Text(p)),
                        ],
                      ),
                    ),
                  )
                  .toList(),
            ),
          ],

          const SizedBox(height: 20),

          ElevatedButton(
            onPressed: onTap,
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.purpleAccent,
              padding: const EdgeInsets.symmetric(horizontal: 25, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
            ),
            child: _isIOS && _isPaying
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _applePurchaseStatus ?? "Processing...",
                        style: const TextStyle(color: Colors.white),
                      ),
                    ],
                  )
                : Text(buttonText, style: const TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  Widget priceWithOffer(String planKey) {
    bool hasOffer = (uiConfig["${planKey}_offer_enabled"] ?? "false") == "true";

    String original = uiConfig["${planKey}_original_price"] ?? "";

    String offer = uiConfig["${planKey}_offer_price"] ?? "";

    return Column(
      children: [
        if (hasOffer)
          Text(
            "₹$original",
            style: const TextStyle(
              decoration: TextDecoration.lineThrough,
              color: Colors.grey,
              fontSize: 18,
            ),
          ),

        Text(
          "₹${hasOffer ? offer : original}",
          style: const TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.bold,
            color: Colors.purpleAccent,
          ),
        ),
      ],
    );
  }

  Future<void> _onRefresh() async {
    await fetchUIConfig();
    await fetchSubscriptionPlans();
  }

  @override
  Widget build(BuildContext context) {
    if (!uiLoaded) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        backgroundColor: const Color.fromARGB(255, 239, 167, 191),
        title: Text(
          uiConfig["appbar_title"] ?? "",
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.bold,
            color: Colors.white,
          ),
          textAlign: TextAlign.center,
          softWrap: true,
          overflow: TextOverflow.visible,
          maxLines: 2,
        ),

        centerTitle: true,
        actions: [
          IconButton(
            icon: const Icon(Icons.settings),
            onPressed: () {
              Navigator.pushNamed(context, '/settings');
            },
          ),
        ],
      ),
      body: SafeArea(
        child: Container(
          decoration: const BoxDecoration(
            color: Color.fromARGB(255, 239, 167, 191),
          ),
          child: SafeArea(
            child: RefreshIndicator(
              onRefresh: _onRefresh,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (!_notificationsEnabled)
                      Container(
                        margin: const EdgeInsets.only(bottom: 16),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: Colors.orange.shade100,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.orange),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.notifications_off,
                              color: Colors.orange,
                            ),
                            const SizedBox(width: 10),

                            Expanded(
                              child: Text(
                                uiConfig["notification_banner_text"] ??
                                    "Enable notifications to receive new lead alerts and important updates.",
                                style: TextStyle(
                                  fontWeight: FontWeight.w500,
                                  fontSize: 14,
                                ),
                              ),
                            ),

                            TextButton(
                              onPressed: _openNotificationSettings,
                              child: Text(
                                uiConfig["notification_button_text"] ??
                                    "Enable",
                              ),
                            ),
                          ],
                        ),
                      ),
                    const SizedBox(height: 20),

                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        _buildStatCard(
                          uiConfig["stat_1_value"] ?? "",
                          uiConfig["stat_1_label"] ?? "",
                        ),

                        _buildStatCard(
                          uiConfig["stat_2_value"] ?? "",
                          uiConfig["stat_2_label"] ?? "",
                        ),

                        _buildStatCard(
                          uiConfig["stat_3_value"] ?? "",
                          uiConfig["stat_3_label"] ?? "",
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    ElevatedButton(
                      onPressed: () {
                        Navigator.pushNamed(context, '/leads');
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 30,
                          vertical: 15,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(25),
                        ),
                      ),
                      child: RichText(
                        textAlign: TextAlign.center,
                        text: TextSpan(
                          children: [
                            TextSpan(
                              text: "${uiConfig["cta_title"]}\n",
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                                color: Colors.purpleAccent,
                              ),
                            ),

                            TextSpan(
                              text: uiConfig["cta_subtitle"] ?? "",
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                                color: Colors.purpleAccent,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),

                    // _commonActionCard(
                    //   icon: Icons.play_circle_fill,
                    //   title: "Watch Video Tutorial",
                    //   subtitle: "See how leads, campaigns & bookings work",
                    //   onTap: () async {
                    //     const videoUrl = "https://your-video-link.com";
                    //     await launchUrl(
                    //       Uri.parse(videoUrl),
                    //       mode: LaunchMode.externalApplication,
                    //     );
                    //   },
                    // ),
                    _inlineVideoCard(),

                    const SizedBox(height: 14),

                    if (_isIOS) ...[
                      const SizedBox(height: 14),
                      if (_pendingApplePurchase != null && !_isPaying) ...[
                        _commonActionCard(
                          icon: Icons.sync_problem,
                          title: "Complete payment verification",
                          subtitle:
                              "Tap to retry verification for your pending purchase.",
                          outlined: true,
                          onTap: () =>
                              _verifyApplePurchase(_pendingApplePurchase!),
                        ),
                        const SizedBox(height: 8),
                      ],
                      _commonActionCard(
                        icon: Icons.restore,
                        title: "Restore account access",
                        subtitle:
                            "Check the active fixed-term plan on your Loki Partnerz account",
                        outlined: true,
                        onTap: _restoreAppleAccount,
                      ),
                      const SizedBox(height: 8),

                      if (_storeKitError != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          _storeKitError!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.redAccent),
                        ),
                      ],
                      const SizedBox(height: 12),
                      _commonActionCard(
                        icon: Icons.support_agent,
                        title: "Contact Support",
                        subtitle: ApiConfig.supportEmail,
                        outlined: true,
                        onTap: _contactSupport,
                      ),
                    ],

                    const SizedBox(height: 14),
                    // _buildPlanCard(
                    //   title: uiConfig["trial_title"] ?? "",
                    //   priceWidget: _planPrice("trial", trialPlan),
                    //   duration: uiConfig["trial_duration"] ?? "",
                    //   points: getPlanPoints("trial"),
                    //   buttonText: "Start Trial Plan",
                    //   onTap: trialPlan == null
                    //       ? null
                    //       : () => _purchasePlan(trialPlan!),
                    // ),
                    _buildPlanCard(
                      title: uiConfig["basic_title"] ?? "",
                      priceWidget: _planPrice("basic", basicPlan),
                      duration: _planDuration(
                        basicPlan,
                        uiConfig["basic_duration"] ?? "",
                      ),
                      points: getPlanPoints("basic"),
                      buttonText: _isIOS
                          ? "Buy with Apple"
                          : "Start Basic Plan",
                      onTap:
                          basicPlan == null ||
                              (_isIOS && !_canBuyApplePlan(basicPlan))
                          ? null
                          : () => _purchasePlan(basicPlan!),
                    ),
                    _buildPlanCard(
                      title: uiConfig["extended_title"] ?? "",
                      priceWidget: _planPrice("extended", extendedPlan),
                      duration: _planDuration(
                        extendedPlan,
                        "${uiConfig["extended_duration"]}\n${uiConfig["extended_save_text"]}",
                      ),
                      points: getPlanPoints("extended"),
                      buttonText: _isIOS
                          ? "Buy with Apple"
                          : "Choose Extended Plan",
                      popular: true,
                      onTap:
                          extendedPlan == null ||
                              (_isIOS && !_canBuyApplePlan(extendedPlan))
                          ? null
                          : () => _purchasePlan(extendedPlan!),
                    ),
                    if (_isIOS) ...[
                      const SizedBox(height: 16),
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 16,
                        children: [
                          TextButton(
                            onPressed: () => launchUrl(
                              Uri.parse(ApiConfig.privacyPolicyUrl),
                              mode: LaunchMode.externalApplication,
                            ),
                            child: const Text("Privacy Policy"),
                          ),
                          TextButton(
                            onPressed: () => launchUrl(
                              Uri.parse(ApiConfig.termsOfUseUrl),
                              mode: LaunchMode.externalApplication,
                            ),
                            child: const Text("Terms of Use"),
                          ),
                        ],
                      ),
                    ],
                    // _buildPlanCard(
                    //   title: "Elite Plan",
                    //   price: "",
                    //   duration: "",
                    //   points: const [],
                    //   buttonText: "Choose Elite Plan",
                    //   isElite: true,
                    //   onTap: () {
                    //     if (elitePlan == null) {
                    //       ScaffoldMessenger.of(context).showSnackBar(
                    //         const SnackBar(
                    //           content: Text("Loading plans, please wait..."),
                    //         ),
                    //       );
                    //       return;
                    //     }
                    //     createRazorpayOrder(elitePlan!);
                    //   },
                    // ),
                    // // _buildPlanCard(
                    //   title: "Elite Plan",
                    //   price: "Custom Pricing",
                    //   duration: "Contact us for details",
                    //   points: [
                    //     "Exclusive leads only for you",
                    //     "Priority support included",
                    //   ],
                    //   buttonText: "Know More",
                    //   isWhatsapp: true,
                    // ),
                    // const SizedBox(height: 30),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// String _buildWistiaHtml(String id) {
//   return '''
// <!DOCTYPE html>
// <html>
// <head>
// <meta name="viewport" content="width=device-width, initial-scale=1.0">
// <script src="https://fast.wistia.com/assets/external/E-v1.js" async></script>
// <style>
// html, body {
//   margin: 0;
//   background: transparent;
// }
// .wistia_embed {
//   width: 100%;
//   height: 100%;
// }
// </style>
// </head>
// <body>

// <div class="wistia_embed wistia_async_$id
//   controlsVisibleOnLoad=true
//   fullscreenButton=true
//   videoFoam=true">
// </div>

// <script>
// window._wq = window._wq || [];
// _wq.push({
//   id: "$id",
//   onReady: function(video) {
//     video.pause();
//   }
// });
// </script>

// </body>
// </html>
// ''';
// }
