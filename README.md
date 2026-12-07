# Hybrid Cloud Automation Lab: Rocky Linux AWX + Terraform + AWS

An end-to-end Infrastructure-as-Code (IaC) and configuration management lab bridging an on-premises **Ansible AWX (K3s)** control plane on **Rocky Linux 9** (hosted via KVM/libvirt on WSL2 Ubuntu) with live **AWS** infrastructure.

## Architecture Overview
- **Control Plane:** Ubuntu WSL2 (`virt-manager` / KVM) hosting a Rocky Linux 9 VM running single-node K3s and **AWX Operator** (`ansible/setup_awx_stack.yml`).
- **Dynamic Discovery:** AWX queries the AWS EC2 API via scoped IAM credentials and tag filters (`Env=aws-lab`) to dynamically populate ephemeral cloud hosts.
- **Networking & Security (`terraform/main.tf`):** Custom VPC (`10.50.0.0/16`) with Public (`10.50.1.0/24`) and Private (`10.50.2.0/24`) subnets, Internet Gateway, Security Groups, and keyless EC2 authentication via **IAM Roles & Instance Profiles**.
- **Storage & Observability (`ansible/configure_aws_nodes.yml`):** Encrypted private **S3 bucket** for automated Nginx log archiving and **Amazon CloudWatch** alarms + Unified Agent for OS memory, disk, and `/var/log/auth.log` streaming.

## Quick Start
1. **Bootstrap Terraform & Provision AWS Stack:** `ansible-playbook ansible/deploy_terraform_stack.yml`
2. **Sync Dynamic Inventory & Configure Nodes in AWX:** Run `ansible/configure_aws_nodes.yml`
3. **Teardown:** `cd terraform && terraform destroy -auto-approve`
