group "default" {
    targets = [
        "wordpress",
    ]
}

variable "_WPR_IMAGE_NAME" {
    type    = string
    validation {
        condition     = _WPR_IMAGE_NAME != ""
        error_message = "_WPR_IMAGE_NAME is required."
    }
}

variable "IMAGE_TAG" {
    type    = string
    validation {
        condition     = IMAGE_TAG != ""
        error_message = "IMAGE_TAG is required."
    }
}

variable "_WPR_VERSION" {
    type    = string
    validation {
        condition     = _WPR_VERSION != ""
        error_message = "_WPR_VERSION is required."
    }
}

variable "BUILD_DATE" {
    type    = string
    validation {
        condition     = BUILD_DATE != ""
        error_message = "BUILD_DATE is required."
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
        BUILD_VERSION = _WPR_VERSION
        BUILD_DATE = BUILD_DATE
        PHP_VERSION = PHP_VERSION
        NODE_VERSION = NODE_VERSION
        INCLUDE_SQLSRV = INCLUDE_SQLSRV
    }

    tags = [
        "${_WPR_IMAGE_NAME}:${IMAGE_TAG}",
    ]
}
