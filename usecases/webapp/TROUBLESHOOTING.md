# Troubleshooting

## Session Cookie Not Set

Check that:
- Cognito callback URL matches ALB DNS name
- User pool client has `code` OAuth flow enabled
- Session timeout is configured (default 3600s)

## CSRF Token Extraction Failed

The test runner uses regex to extract CSRF token. If Cognito changes HTML format:
1. Check `extractCSRFToken()` and `extractCSRFTokenAlt()` functions
2. Update regex patterns to match new HTML structure

## TargetGroupBinding Not Working

Verify:
- Target group has `eks:eks-cluster-name` tag
- Security group allows ALB to reach pods on port 8080
- EKS Auto Mode controller is running
