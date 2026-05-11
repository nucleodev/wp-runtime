group "default" {
    targets = [
        "wordpress",
    ]
}

variable "COMPOSER_AUTH" {
    type    = string
    validation {
        condition     = COMPOSER_AUTH != ""
        error_message = "COMPOSER_AUTH is required."
    }
}

variable "_NW_DEV_IMAGE_NAME" {
    type    = string
    validation {
        condition     = _NW_DEV_IMAGE_NAME != ""
        error_message = "_NW_DEV_IMAGE_NAME is required."
    }
}

variable "IMAGE_TAG" {
    type    = string
    validation {
        condition     = IMAGE_TAG != ""
        error_message = "IMAGE_TAG is required."
    }
}

variable "_NW_DEV_VERSION" {
    type    = string
    validation {
        condition     = _NW_DEV_VERSION != ""
        error_message = "_NW_DEV_VERSION is required."
    }
}

variable "PHP_VERSION" {
    type    = string
    validation {
        condition     = PHP_VERSION != ""
        error_message = "PHP_VERSION is required."
    }
}

variable "NODE_VERSION" {
    type    = string
    validation {
        condition     = NODE_VERSION != ""
        error_message = "NODE_VERSION is required."
    }
}

variable "INCLUDE_SQLSRV" {
    type    = string
    validation {
        condition     = INCLUDE_SQLSRV != ""
        error_message = "INCLUDE_SQLSRV is required."
    }
}

target "wordpress" {
    context    = "."
    dockerfile = "Dockerfile"

    args = {
        BUILDER_VERSION = _NW_DEV_VERSION
        PHP_VERSION = PHP_VERSION
        NODE_VERSION = NODE_VERSION
        INCLUDE_SQLSRV = INCLUDE_SQLSRV
    }

    secret = [
        "id=composer_auth,env=COMPOSER_AUTH",
    ]

    tags = [
        "${_NW_DEV_IMAGE_NAME}:${IMAGE_TAG}",
    ]
}
