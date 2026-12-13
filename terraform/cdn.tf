# HTTPS for the site, without needing a domain name.
#
# An ACM certificate can only be issued for a domain you own; AWS will not issue one for the
# load balancer's *.elb.amazonaws.com name. CloudFront provides HTTPS on its own
# *.cloudfront.net name with an AWS-managed certificate, so it sits in front of the ALB:
#
#   https://<live>.cloudfront.net  --HTTP-->  ALB :80   (LIVE colour)
#   https://<test>.cloudfront.net  --HTTP-->  ALB :8080 (TEST / idle colour)
#
# Visitors' HTTP requests are redirected to HTTPS. Caching is disabled so every release and
# traffic switch is visible immediately (the blue-green switch still happens on the ALB).
# The CloudFront-to-ALB hop is plain HTTP inside AWS's network; the ALB itself still answers
# plain HTTP too, because the pipeline's health checks call it directly.

data "aws_cloudfront_cache_policy" "disabled" {
  name = "Managed-CachingDisabled"
}

data "aws_cloudfront_origin_request_policy" "all_viewer" {
  name = "Managed-AllViewer"
}

# Adds HSTS and other security headers; headers the app already sets are kept.
data "aws_cloudfront_response_headers_policy" "security" {
  name = "Managed-SecurityHeadersPolicy"
}

locals {
  cdn_origins = {
    live = local.live_port
    test = local.test_port
  }

  # HTTPS links when the CDN is enabled, otherwise null.
  https_live_url = try("https://${aws_cloudfront_distribution.site["live"].domain_name}", null)
  https_test_url = try("https://${aws_cloudfront_distribution.site["test"].domain_name}", null)
  # Link shown in the manual approval step: HTTPS when available, else the ALB test listener.
  approval_test_url = coalesce(local.https_test_url, "http://${aws_lb.main.dns_name}:${local.test_port}")
}

# Optional (var.enable_https_cdn): new AWS accounts are refused CloudFront until AWS Support
# verifies them ("Your account must be verified before you can add new CloudFront resources").
resource "aws_cloudfront_distribution" "site" {
  for_each = var.enable_https_cdn ? local.cdn_origins : {}

  enabled         = true
  comment         = "${local.name} ${each.key} (HTTPS in front of ALB port ${each.value})"
  is_ipv6_enabled = true
  http_version    = "http2and3"
  # Edge locations in North America, Europe, Asia (incl. India), Middle East and Africa.
  price_class = "PriceClass_200"

  origin {
    origin_id   = "alb-${each.key}"
    domain_name = aws_lb.main.dns_name

    custom_origin_config {
      http_port              = each.value
      https_port             = 443
      origin_protocol_policy = "http-only"
      origin_ssl_protocols   = ["TLSv1.2"]
    }
  }

  default_cache_behavior {
    target_origin_id           = "alb-${each.key}"
    viewer_protocol_policy     = "redirect-to-https"
    allowed_methods            = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"]
    cached_methods             = ["GET", "HEAD"]
    compress                   = true
    cache_policy_id            = data.aws_cloudfront_cache_policy.disabled.id
    origin_request_policy_id   = data.aws_cloudfront_origin_request_policy.all_viewer.id
    response_headers_policy_id = data.aws_cloudfront_response_headers_policy.security.id
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    cloudfront_default_certificate = true
  }

  tags = { Name = "${local.name}-${each.key}-cdn" }
}
