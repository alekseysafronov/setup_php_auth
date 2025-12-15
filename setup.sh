#!/bin/bash

# Цвета для вывода
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Функции для красивого вывода
print_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

print_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

print_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Проверка на root
check_root() {
    if [ "$EUID" -ne 0 ]; then 
        print_warning "Рекомендуется запускать скрипт с правами root (sudo)"
        read -p "Продолжить без root? (y/n): " -n 1 -r
        echo
        if [[ ! $REPLY =~ ^[Yy]$ ]]; then
            exit 1
        fi
    fi
}

# Определение дистрибутива
detect_distro() {
    if [ -f /etc/os-release ]; then
        . /etc/os-release
        OS=$NAME
        VER=$VERSION_ID
    elif type lsb_release >/dev/null 2>&1; then
        OS=$(lsb_release -si)
        VER=$(lsb_release -sr)
    elif [ -f /etc/lsb-release ]; then
        . /etc/lsb-release
        OS=$DISTRIB_ID
        VER=$DISTRIB_RELEASE
    elif [ -f /etc/debian_version ]; then
        OS=Debian
        VER=$(cat /etc/debian_version)
    else
        OS=$(uname -s)
        VER=$(uname -r)
    fi
    
    print_info "Обнаружена система: $OS $VER"
}

# Установка зависимостей для Ubuntu/Debian
install_dependencies_debian() {
    print_info "Обновление пакетов..."
    apt-get update
    
    print_info "Установка Apache, PHP, SQLite и расширений..."
    apt-get install -y \
        apache2 \
        php \
        libapache2-mod-php \
        php-sqlite3 \
        php-json \
        sqlite3 \
        curl \
        unzip
    
    # Включение модулей Apache
    a2enmod rewrite
    a2enmod headers
    
    print_success "Зависимости установлены"
}

# Установка зависимостей для CentOS/RHEL/Fedora
install_dependencies_centos() {
    print_info "Обновление пакетов..."
    yum update -y
    
    if [ -f /etc/redhat-release ]; then
        # CentOS/RHEL 7/8
        if grep -q "release 7" /etc/redhat-release; then
            yum install -y epel-release yum-utils
            yum install -y httpd php php-sqlite3 php-json sqlite curl unzip
        elif grep -q "release 8" /etc/redhat-release; then
            dnf install -y epel-release
            dnf install -y httpd php php-sqlite3 php-json sqlite curl unzip
        fi
    elif [ -f /etc/fedora-release ]; then
        # Fedora
        dnf install -y httpd php php-sqlite3 php-json sqlite curl unzip
    fi
    
    # Настройка SELinux для SQLite
    if command -v setsebool >/dev/null 2>&1; then
        setsebool -P httpd_unified 1
    fi
    
    print_success "Зависимости установлены"
}

# Установка зависимостей для Arch Linux
install_dependencies_arch() {
    print_info "Обновление пакетов..."
    pacman -Syu --noconfirm
    
    print_info "Установка Apache, PHP, SQLite..."
    pacman -S --noconfirm \
        apache \
        php \
        php-sqlite \
        sqlite \
        curl \
        unzip
    
    print_success "Зависимости установлены"
}

# Установка зависимостей
install_dependencies() {
    case $OS in
        *Ubuntu*|*Debian*)
            install_dependencies_debian
            ;;
        *CentOS*|*Red*Hat*|*Fedora*)
            install_dependencies_centos
            ;;
        *Arch*)
            install_dependencies_arch
            ;;
        *)
            print_error "Неподдерживаемая система: $OS"
            print_info "Пожалуйста, установите вручную:"
            print_info "- Apache (httpd)"
            print_info "- PHP с поддержкой SQLite"
            print_info "- SQLite"
            print_info "- curl, unzip"
            exit 1
            ;;
    esac
}

# Создание структуры проекта
create_project_structure() {
    local project_dir="/var/www/simple-auth"
    
    print_info "Создание структуры проекта в $project_dir..."
    
    # Создание директорий
    mkdir -p "$project_dir"/{database,config,includes,css,js,api}
    mkdir -p "$project_dir"/css
    mkdir -p "$project_dir"/js
    
    # Установка прав
    chmod 755 "$project_dir"
    chmod 777 "$project_dir/database"
    
    print_success "Структура проекта создана"
}

# Создание конфигурации базы данных
create_database_config() {
    cat > /var/www/simple-auth/config/database.php << 'EOF'
<?php
class Database {
    private $pdo;
    
    public function __construct() {
        try {
            // Создаем папку database если ее нет
            if (!file_exists('database')) {
                mkdir('database', 0777, true);
            }
            
            // Подключаемся к SQLite
            $this->pdo = new PDO('sqlite:database/app.db');
            $this->pdo->setAttribute(PDO::ATTR_ERRMODE, PDO::ERRMODE_EXCEPTION);
            $this->pdo->setAttribute(PDO::ATTR_DEFAULT_FETCH_MODE, PDO::FETCH_ASSOC);
            
            // Создаем таблицы если их нет
            $this->createTables();
            
        } catch(PDOException $e) {
            die("Ошибка подключения к базе данных: " . $e->getMessage());
        }
    }
    
    private function createTables() {
        // Таблица пользователей
        $this->pdo->exec("
            CREATE TABLE IF NOT EXISTS users (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                username TEXT UNIQUE NOT NULL,
                password TEXT NOT NULL,
                email TEXT,
                created_at DATETIME DEFAULT CURRENT_TIMESTAMP
            )
        ");
        
        // Таблица данных пользователей
        $this->pdo->exec("
            CREATE TABLE IF NOT EXISTS user_data (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                user_id INTEGER NOT NULL,
                data_type TEXT NOT NULL,
                content TEXT,
                created_at DATETIME DEFAULT CURRENT_TIMESTAMP,
                FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
            )
        ");
        
        // Таблица сессий
        $this->pdo->exec("
            CREATE TABLE IF NOT EXISTS sessions (
                session_id TEXT PRIMARY KEY,
                user_id INTEGER NOT NULL,
                expires DATETIME NOT NULL,
                FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
            )
        ");
    }
    
    public function getConnection() {
        return $this->pdo;
    }
}

// Создаем глобальный объект базы данных
$db = new Database();
$pdo = $db->getConnection();
?>
EOF
    
    print_success "Конфигурация базы данных создана"
}

# Создание файла auth.php
create_auth_file() {
    cat > /var/www/simple-auth/includes/auth.php << 'EOF'
<?php
require_once 'config/database.php';

class Auth {
    private $pdo;
    
    public function __construct($pdo) {
        $this->pdo = $pdo;
    }
    
    public function register($username, $password, $email = '') {
        $stmt = $this->pdo->prepare("SELECT id FROM users WHERE username = ?");
        $stmt->execute([$username]);
        
        if ($stmt->fetch()) {
            return ['success' => false, 'message' => 'Пользователь уже существует'];
        }
        
        $hashedPassword = password_hash($password, PASSWORD_DEFAULT);
        
        $stmt = $this->pdo->prepare("
            INSERT INTO users (username, password, email) 
            VALUES (?, ?, ?)
        ");
        
        if ($stmt->execute([$username, $hashedPassword, $email])) {
            $userId = $this->pdo->lastInsertId();
            $this->createInitialData($userId);
            return ['success' => true, 'user_id' => $userId];
        }
        
        return ['success' => false, 'message' => 'Ошибка при регистрации'];
    }
    
    public function login($username, $password) {
        $stmt = $this->pdo->prepare("
            SELECT id, username, password 
            FROM users 
            WHERE username = ?
        ");
        $stmt->execute([$username]);
        $user = $stmt->fetch();
        
        if (!$user) {
            return ['success' => false, 'message' => 'Пользователь не найден'];
        }
        
        if (password_verify($password, $user['password'])) {
            session_start();
            $_SESSION['user_id'] = $user['id'];
            $_SESSION['username'] = $user['username'];
            $_SESSION['logged_in'] = true;
            
            return ['success' => true, 'user' => $user];
        }
        
        return ['success' => false, 'message' => 'Неверный пароль'];
    }
    
    public function logout() {
        session_start();
        session_destroy();
        return ['success' => true];
    }
    
    public function isLoggedIn() {
        session_start();
        return isset($_SESSION['logged_in']) && $_SESSION['logged_in'] === true;
    }
    
    public function getCurrentUser() {
        session_start();
        if ($this->isLoggedIn()) {
            return [
                'id' => $_SESSION['user_id'],
                'username' => $_SESSION['username']
            ];
        }
        return null;
    }
    
    private function createInitialData($userId) {
        $initialNotes = [
            'Добро пожаловать в ваше приложение!',
            'Это ваша первая заметка'
        ];
        
        $initialTodos = [
            'Изучить PHP',
            'Создать свой проект'
        ];
        
        foreach ($initialNotes as $note) {
            $this->saveUserData($userId, 'note', $note);
        }
        
        foreach ($initialTodos as $todo) {
            $this->saveUserData($userId, 'todo', $todo);
        }
    }
    
    public function saveUserData($userId, $type, $content) {
        $stmt = $this->pdo->prepare("
            INSERT INTO user_data (user_id, data_type, content)
            VALUES (?, ?, ?)
        ");
        return $stmt->execute([$userId, $type, $content]);
    }
    
    public function getUserData($userId, $type = null) {
        if ($type) {
            $stmt = $this->pdo->prepare("
                SELECT * FROM user_data 
                WHERE user_id = ? AND data_type = ?
                ORDER BY created_at DESC
            ");
            $stmt->execute([$userId, $type]);
        } else {
            $stmt = $this->pdo->prepare("
                SELECT * FROM user_data 
                WHERE user_id = ? 
                ORDER BY created_at DESC
            ");
            $stmt->execute([$userId]);
        }
        return $stmt->fetchAll();
    }
    
    public function deleteUserData($dataId, $userId) {
        $stmt = $this->pdo->prepare("
            DELETE FROM user_data 
            WHERE id = ? AND user_id = ?
        ");
        return $stmt->execute([$dataId, $userId]);
    }
}

$auth = new Auth($pdo);
?>
EOF
    
    print_success "Файл auth.php создан"
}

# Создание файла functions.php
create_functions_file() {
    cat > /var/www/simple-auth/includes/functions.php << 'EOF'
<?php
function escape($string) {
    return htmlspecialchars($string, ENT_QUOTES, 'UTF-8');
}

function redirect($url) {
    header("Location: $url");
    exit();
}

function isPost() {
    return $_SERVER['REQUEST_METHOD'] === 'POST';
}

function getPost($key, $default = '') {
    return isset($_POST[$key]) ? escape($_POST[$key]) : $default;
}
?>
EOF
    
    print_success "Файл functions.php создан"
}

# Создание главной страницы
create_index_file() {
    cat > /var/www/simple-auth/index.php << 'EOF'
<?php
require_once 'includes/auth.php';
require_once 'includes/functions.php';

$user = $auth->getCurrentUser();

if ($user) {
    redirect('dashboard.php');
}
?>
<!DOCTYPE html>
<html lang="ru">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>Главная - Простая авторизация</title>
    <link rel="stylesheet" href="css/style.css">
    <link rel="stylesheet" href="https://cdnjs.cloudflare.com/ajax/libs/font-awesome/6.4.0/css/all.min.css">
</head>
<body>
    <div class="container">
        <div class="hero">
            <h1><i class="fas fa-lock"></i> Простая авторизация</h1>
            <p>Простое и безопасное приложение для управления вашими данными</p>
            
            <div class="features">
                <div class="feature">
                    <i class="fas fa-shield-alt"></i>
                    <h3>Безопасность</h3>
                    <p>Пароли хранятся в зашифрованном виде</p>
                </div>
                <div class="feature">
                    <i class="fas fa-database"></i>
                    <h3>SQLite</h3>
                    <p>Не требует настройки сервера баз данных</p>
                </div>
                <div class="feature">
                    <i class="fas fa-mobile-alt"></i>
                    <h3>Адаптивность</h3>
                    <p>Работает на любом устройстве</p>
                </div>
            </div>
            
            <div class="auth-buttons">
                <a href="login.php" class="btn btn-primary">
                    <i class="fas fa-sign-in-alt"></i> Войти
                </a>
                <a href="register.php" class="btn btn-secondary">
                    <i class="fas fa-user-plus"></i> Регистрация
                </a>
            </div>
        </div>
        
        <div class="info-section">
            <h2>Как это работает?</h2>
            <div class="steps">
                <div class="step">
                    <div class="step-number">1</div>
                    <h3>Регистрация</h3>
                    <p>Создайте аккаунт с логином и паролем</p>
                </div>
                <div class="step">
                    <div class="step-number">2</div>
                    <h3>Вход</h3>
                    <p>Авторизуйтесь в системе</p>
                </div>
                <div class="step">
                    <div class="step-number">3</div>
                    <h3>Управление данными</h3>
                    <p>Создавайте заметки и задачи</p>
                </div>
            </div>
        </div>
    </div>
    
    <footer>
        <p>Простое приложение на PHP & SQLite &copy; <?php echo date('Y'); ?></p>
    </footer>
    
    <script src="js/script.js"></script>
</body>
</html>
EOF
    
    print_success "Главная страница создана"
}

# Создание страницы регистрации
create_register_file() {
    cat > /var/www/simple-auth/register.php << 'EOF'
<?php
require_once 'includes/auth.php';
require_once 'includes/functions.php';

$error = '';
$success = '';

if (isPost()) {
    $username = getPost('username');
    $password = getPost('password');
    $email = getPost('email');
    $confirm_password = getPost('confirm_password');
    
    if (empty($username) || empty($password)) {
        $error = 'Заполните все обязательные поля';
    } elseif ($password !== $confirm_password) {
        $error = 'Пароли не совпадают';
    } elseif (strlen($password) < 6) {
        $error = 'Пароль должен быть не менее 6 символов';
    } else {
        $result = $auth->register($username, $password, $email);
        
        if ($result['success']) {
            $success = 'Регистрация успешна! Теперь вы можете войти.';
            $username = $email = '';
        } else {
            $error = $result['message'];
        }
    }
}
?>
<!DOCTYPE html>
<html lang="ru">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>Регистрация</title>
    <link rel="stylesheet" href="css/style.css">
    <link rel="stylesheet" href="https://cdnjs.cloudflare.com/ajax/libs/font-awesome/6.4.0/css/all.min.css">
</head>
<body>
    <div class="container">
        <div class="form-container">
            <div class="form-header">
                <h1><i class="fas fa-user-plus"></i> Регистрация</h1>
                <p>Создайте новый аккаунт</p>
            </div>
            
            <?php if ($error): ?>
                <div class="alert alert-error">
                    <i class="fas fa-exclamation-circle"></i> <?php echo $error; ?>
                </div>
            <?php endif; ?>
            
            <?php if ($success): ?>
                <div class="alert alert-success">
                    <i class="fas fa-check-circle"></i> <?php echo $success; ?>
                    <p><a href="login.php">Перейти ко входу</a></p>
                </div>
            <?php endif; ?>
            
            <form method="POST" action="" class="auth-form">
                <div class="form-group">
                    <label for="username">
                        <i class="fas fa-user"></i> Имя пользователя *
                    </label>
                    <input type="text" id="username" name="username" 
                           value="<?php echo isset($username) ? escape($username) : ''; ?>" 
                           required>
                </div>
                
                <div class="form-group">
                    <label for="email">
                        <i class="fas fa-envelope"></i> Email (необязательно)
                    </label>
                    <input type="email" id="email" name="email" 
                           value="<?php echo isset($email) ? escape($email) : ''; ?>">
                </div>
                
                <div class="form-group">
                    <label for="password">
                        <i class="fas fa-lock"></i> Пароль *
                    </label>
                    <input type="password" id="password" name="password" required 
                           minlength="6">
                    <div class="password-strength" id="password-strength"></div>
                </div>
                
                <div class="form-group">
                    <label for="confirm_password">
                        <i class="fas fa-lock"></i> Подтверждение пароля *
                    </label>
                    <input type="password" id="confirm_password" name="confirm_password" required>
                    <div class="password-match" id="password-match"></div>
                </div>
                
                <button type="submit" class="btn btn-primary btn-block">
                    <i class="fas fa-user-plus"></i> Зарегистрироваться
                </button>
                
                <div class="form-links">
                    <p>Уже есть аккаунт? <a href="login.php">Войти</a></p>
                    <p><a href="index.php"><i class="fas fa-home"></i> На главную</a></p>
                </div>
            </form>
        </div>
    </div>
    
    <script src="js/script.js"></script>
</body>
</html>
EOF
    
    print_success "Страница регистрации создана"
}

# Создание страницы входа
create_login_file() {
    cat > /var/www/simple-auth/login.php << 'EOF'
<?php
require_once 'includes/auth.php';
require_once 'includes/functions.php';

if ($auth->isLoggedIn()) {
    redirect('dashboard.php');
}

$error = '';

if (isPost()) {
    $username = getPost('username');
    $password = getPost('password');
    
    if (empty($username) || empty($password)) {
        $error = 'Заполните все поля';
    } else {
        $result = $auth->login($username, $password);
        
        if ($result['success']) {
            redirect('dashboard.php');
        } else {
            $error = $result['message'];
        }
    }
}
?>
<!DOCTYPE html>
<html lang="ru">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>Вход в систему</title>
    <link rel="stylesheet" href="css/style.css">
    <link rel="stylesheet" href="https://cdnjs.cloudflare.com/ajax/libs/font-awesome/6.4.0/css/all.min.css">
</head>
<body>
    <div class="container">
        <div class="form-container">
            <div class="form-header">
                <h1><i class="fas fa-sign-in-alt"></i> Вход в систему</h1>
                <p>Войдите в свой аккаунт</p>
            </div>
            
            <?php if ($error): ?>
                <div class="alert alert-error">
                    <i class="fas fa-exclamation-circle"></i> <?php echo $error; ?>
                </div>
            <?php endif; ?>
            
            <form method="POST" action="" class="auth-form">
                <div class="form-group">
                    <label for="username">
                        <i class="fas fa-user"></i> Имя пользователя
                    </label>
                    <input type="text" id="username" name="username" required>
                </div>
                
                <div class="form-group">
                    <label for="password">
                        <i class="fas fa-lock"></i> Пароль
                    </label>
                    <input type="password" id="password" name="password" required>
                </div>
                
                <button type="submit" class="btn btn-primary btn-block">
                    <i class="fas fa-sign-in-alt"></i> Войти
                </button>
                
                <div class="form-links">
                    <p>Нет аккаунта? <a href="register.php">Зарегистрироваться</a></p>
                    <p><a href="index.php"><i class="fas fa-home"></i> На главную</a></p>
                </div>
            </form>
            
            <div class="demo-credentials">
                <h3><i class="fas fa-info-circle"></i> Для тестирования</h3>
                <p>Вы можете создать тестовый аккаунт на странице регистрации</p>
            </div>
        </div>
    </div>
    
    <script src="js/script.js"></script>
</body>
</html>
EOF
    
    print_success "Страница входа создана"
}

# Создание dashboard.php
create_dashboard_file() {
    cat > /var/www/simple-auth/dashboard.php << 'EOF'
<?php
require_once 'includes/auth.php';
require_once 'includes/functions.php';

if (!$auth->isLoggedIn()) {
    redirect('login.php');
}

$user = $auth->getCurrentUser();
$notes = $auth->getUserData($user['id'], 'note');
$todos = $auth->getUserData($user['id'], 'todo');
?>
<!DOCTYPE html>
<html lang="ru">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>Личный кабинет</title>
    <link rel="stylesheet" href="css/style.css">
    <link rel="stylesheet" href="https://cdnjs.cloudflare.com/ajax/libs/font-awesome/6.4.0/css/all.min.css">
</head>
<body>
    <div class="container">
        <header class="dashboard-header">
            <div class="user-info">
                <h1><i class="fas fa-user-circle"></i> Добро пожаловать, <?php echo escape($user['username']); ?>!</h1>
                <p>ID: <?php echo $user['id']; ?> | 
                   <a href="logout.php" class="logout-link">
                       <i class="fas fa-sign-out-alt"></i> Выйти
                   </a>
                </p>
            </div>
            <div class="stats">
                <div class="stat">
                    <i class="fas fa-sticky-note"></i>
                    <span><?php echo count($notes); ?> заметок</span>
                </div>
                <div class="stat">
                    <i class="fas fa-tasks"></i>
                    <span><?php echo count($todos); ?> задач</span>
                </div>
            </div>
        </header>
        
        <div class="dashboard-content">
            <div class="section">
                <div class="section-header">
                    <h2><i class="fas fa-sticky-note"></i> Мои заметки</h2>
                    <button class="btn btn-small" onclick="showNoteForm()">
                        <i class="fas fa-plus"></i> Добавить
                    </button>
                </div>
                
                <div class="note-form" id="noteForm" style="display: none;">
                    <div class="form-group">
                        <textarea id="newNote" placeholder="Введите текст заметки..." rows="3"></textarea>
                    </div>
                    <button onclick="saveNote()" class="btn btn-primary">
                        <i class="fas fa-save"></i> Сохранить
                    </button>
                    <button onclick="hideNoteForm()" class="btn btn-secondary">
                        <i class="fas fa-times"></i> Отмена
                    </button>
                </div>
                
                <div class="notes-list" id="notesList">
                    <?php if (empty($notes)): ?>
                        <div class="empty-state">
                            <i class="fas fa-sticky-note"></i>
                            <p>У вас пока нет заметок</p>
                        </div>
                    <?php else: ?>
                        <?php foreach ($notes as $note): ?>
                            <div class="note-item" data-id="<?php echo $note['id']; ?>">
                                <div class="note-content">
                                    <?php echo nl2br(escape($note['content'])); ?>
                                </div>
                                <div class="note-meta">
                                    <small><?php echo date('d.m.Y H:i', strtotime($note['created_at'])); ?></small>
                                    <button class="btn-icon" onclick="deleteNote(<?php echo $note['id']; ?>)">
                                        <i class="fas fa-trash"></i>
                                    </button>
                                </div>
                            </div>
                        <?php endforeach; ?>
                    <?php endif; ?>
                </div>
            </div>
            
            <div class="section">
                <div class="section-header">
                    <h2><i class="fas fa-tasks"></i> Мои задачи</h2>
                    <button class="btn btn-small" onclick="showTodoForm()">
                        <i class="fas fa-plus"></i> Добавить
                    </button>
                </div>
                
                <div class="todo-form" id="todoForm" style="display: none;">
                    <div class="form-group">
                        <input type="text" id="newTodo" placeholder="Введите задачу...">
                    </div>
                    <button onclick="saveTodo()" class="btn btn-primary">
                        <i class="fas fa-save"></i> Сохранить
                    </button>
                    <button onclick="hideTodoForm()" class="btn btn-secondary">
                        <i class="fas fa-times"></i> Отмена
                    </button>
                </div>
                
                <div class="todos-list" id="todosList">
                    <?php if (empty($todos)): ?>
                        <div class="empty-state">
                            <i class="fas fa-tasks"></i>
                            <p>У вас пока нет задач</p>
                        </div>
                    <?php else: ?>
                        <?php foreach ($todos as $todo): ?>
                            <div class="todo-item" data-id="<?php echo $todo['id']; ?>">
                                <label class="checkbox-container">
                                    <input type="checkbox" 
                                           onchange="toggleTodo(<?php echo $todo['id']; ?>, this)"
                                           <?php echo (strpos($todo['content'], '[DONE]') !== false) ? 'checked' : ''; ?>>
                                    <span class="checkmark"></span>
                                </label>
                                <div class="todo-content <?php echo (strpos($todo['content'], '[DONE]') !== false) ? 'done' : ''; ?>">
                                    <?php echo escape(str_replace('[DONE] ', '', $todo['content'])); ?>
                                </div>
                                <button class="btn-icon" onclick="deleteTodo(<?php echo $todo['id']; ?>)">
                                    <i class="fas fa-trash"></i>
                                </button>
                            </div>
                        <?php endforeach; ?>
                    <?php endif; ?>
                </div>
            </div>
            
            <div class="section">
                <div class="section-header">
                    <h2><i class="fas fa-info-circle"></i> Информация</h2>
                </div>
                <div class="info-box">
                    <p><i class="fas fa-database"></i> Данные хранятся в SQLite базе</p>
                    <p><i class="fas fa-code"></i> Технологии: PHP, SQLite, JavaScript</p>
                    <p><i class="fas fa-shield-alt"></i> Пароли защищены хэшированием</p>
                    <p><i class="fas fa-user"></i> Ваш ID: <?php echo $user['id']; ?></p>
                </div>
            </div>
        </div>
    </div>
    
    <script src="js/script.js"></script>
    <script>
        const userId = <?php echo $user['id']; ?>;
        
        function showNoteForm() {
            document.getElementById('noteForm').style.display = 'block';
        }
        
        function hideNoteForm() {
            document.getElementById('noteForm').style.display = 'none';
            document.getElementById('newNote').value = '';
        }
        
        function showTodoForm() {
            document.getElementById('todoForm').style.display = 'block';
        }
        
        function hideTodoForm() {
            document.getElementById('todoForm').style.display = 'none';
            document.getElementById('newTodo').value = '';
        }
    </script>
</body>
</html>
EOF
    
    print_success "Dashboard создан"
}

# Создание logout.php
create_logout_file() {
    cat > /var/www/simple-auth/logout.php << 'EOF'
<?php
require_once 'includes/auth.php';
require_once 'includes/functions.php';

$auth->logout();
redirect('index.php');
?>
EOF
    
    print_success "Страница выхода создана"
}

# Создание API файлов
create_api_files() {
    # save_data.php
    cat > /var/www/simple-auth/api/save_data.php << 'EOF'
<?php
require_once '../includes/auth.php';
require_once '../includes/functions.php';

header('Content-Type: application/json');

if (!$auth->isLoggedIn()) {
    echo json_encode(['success' => false, 'message' => 'Не авторизован']);
    exit;
}

$user = $auth->getCurrentUser();

if ($_SERVER['REQUEST_METHOD'] === 'POST') {
    $input = json_decode(file_get_contents('php://input'), true);
    
    $type = $input['type'] ?? '';
    $content = $input['content'] ?? '';
    
    if (empty($type) || empty($content)) {
        echo json_encode(['success' => false, 'message' => 'Неверные данные']);
        exit;
    }
    
    $result = $auth->saveUserData($user['id'], $type, $content);
    
    if ($result) {
        $dataId = $pdo->lastInsertId();
        echo json_encode([
            'success' => true,
            'id' => $dataId,
            'created_at' => date('d.m.Y H:i')
        ]);
    } else {
        echo json_encode(['success' => false, 'message' => 'Ошибка сохранения']);
    }
} else {
    echo json_encode(['success' => false, 'message' => 'Метод не поддерживается']);
}
?>
EOF

    # get_data.php
    cat > /var/www/simple-auth/api/get_data.php << 'EOF'
<?php
require_once '../includes/auth.php';
require_once '../includes/functions.php';

header('Content-Type: application/json');

if (!$auth->isLoggedIn()) {
    echo json_encode(['success' => false, 'message' => 'Не авторизован']);
    exit;
}

$user = $auth->getCurrentUser();
$type = $_GET['type'] ?? '';

if ($type) {
    $data = $auth->getUserData($user['id'], $type);
    echo json_encode(['success' => true, 'data' => $data]);
} else {
    echo json_encode(['success' => false, 'message' => 'Укажите тип данных']);
}
?>
EOF

    # delete_data.php
    cat > /var/www/simple-auth/api/delete_data.php << 'EOF'
<?php
require_once '../includes/auth.php';
require_once '../includes/functions.php';

header('Content-Type: application/json');

if (!$auth->isLoggedIn()) {
    echo json_encode(['success' => false, 'message' => 'Не авторизован']);
    exit;
}

$user = $auth->getCurrentUser();

if ($_SERVER['REQUEST_METHOD'] === 'DELETE') {
    $dataId = $_GET['id'] ?? 0;
    
    if ($dataId) {
        $result = $auth->deleteUserData($dataId, $user['id']);
        echo json_encode(['success' => $result]);
    } else {
        echo json_encode(['success' => false, 'message' => 'Не указан ID']);
    }
} else {
    echo json_encode(['success' => false, 'message' => 'Метод не поддерживается']);
}
?>
EOF
    
    print_success "API файлы созданы"
}

# Создание CSS файла
create_css_file() {
    cat > /var/www/simple-auth/css/style.css << 'EOF'
* {
    margin: 0;
    padding: 0;
    box-sizing: border-box;
}

body {
    font-family: 'Segoe UI', Tahoma, Geneva, Verdana, sans-serif;
    line-height: 1.6;
    color: #333;
    background: linear-gradient(135deg, #f5f7fa 0%, #c3cfe2 100%);
    min-height: 100vh;
}

.container {
    max-width: 1200px;
    margin: 0 auto;
    padding: 20px;
}

.btn {
    display: inline-block;
    padding: 10px 20px;
    border: none;
    border-radius: 5px;
    cursor: pointer;
    text-decoration: none;
    font-size: 16px;
    transition: all 0.3s ease;
}

.btn-primary {
    background-color: #4a6fa5;
    color: white;
}

.btn-primary:hover {
    background-color: #385d8a;
    transform: translateY(-2px);
}

.btn-secondary {
    background-color: #6c757d;
    color: white;
}

.btn-secondary:hover {
    background-color: #5a6268;
}

.btn-small {
    padding: 5px 10px;
    font-size: 14px;
}

.btn-block {
    display: block;
    width: 100%;
    text-align: center;
}

.btn-icon {
    background: none;
    border: none;
    color: #666;
    cursor: pointer;
    padding: 5px;
}

.btn-icon:hover {
    color: #ff4757;
}

.form-container {
    max-width: 500px;
    margin: 50px auto;
    background: white;
    padding: 30px;
    border-radius: 10px;
    box-shadow: 0 5px 15px rgba(0,0,0,0.1);
}

.form-header {
    text-align: center;
    margin-bottom: 30px;
}

.form-header h1 {
    color: #4a6fa5;
    margin-bottom: 10px;
}

.form-group {
    margin-bottom: 20px;
}

.form-group label {
    display: block;
    margin-bottom: 5px;
    color: #555;
    font-weight: 500;
}

.form-group input,
.form-group textarea,
.form-group select {
    width: 100%;
    padding: 10px;
    border: 1px solid #ddd;
    border-radius: 5px;
    font-size: 16px;
}

.form-group input:focus,
.form-group textarea:focus {
    outline: none;
    border-color: #4a6fa5;
}

.auth-form {
    margin-top: 20px;
}

.form-links {
    margin-top: 20px;
    text-align: center;
}

.form-links a {
    color: #4a6fa5;
    text-decoration: none;
}

.form-links a:hover {
    text-decoration: underline;
}

.alert {
    padding: 15px;
    border-radius: 5px;
    margin-bottom: 20px;
}

.alert-error {
    background-color: #ffeaea;
    color: #d63031;
    border-left: 4px solid #d63031;
}

.alert-success {
    background-color: #e8f6ef;
    color: #27ae60;
    border-left: 4px solid #27ae60;
}

.hero {
    text-align: center;
    padding: 60px 20px;
    color: #333;
}

.hero h1 {
    font-size: 3em;
    margin-bottom: 20px;
    color: #4a6fa5;
}

.hero p {
    font-size: 1.2em;
    color: #666;
    margin-bottom: 40px;
}

.features {
    display: flex;
    justify-content: center;
    flex-wrap: wrap;
    gap: 30px;
    margin: 40px 0;
}

.feature {
    flex: 1;
    min-width: 250px;
    padding: 20px;
    background: white;
    border-radius: 10px;
    box-shadow: 0 3px 10px rgba(0,0,0,0.1);
    text-align: center;
}

.feature i {
    font-size: 2.5em;
    color: #4a6fa5;
    margin-bottom: 15px;
}

.auth-buttons {
    margin-top: 40px;
}

.auth-buttons .btn {
    margin: 0 10px;
    padding: 15px 30px;
    font-size: 18px;
}

.dashboard-header {
    background: white;
    padding: 20px;
    border-radius: 10px;
    box-shadow: 0 3px 10px rgba(0,0,0,0.1);
    margin-bottom: 30px;
    display: flex;
    justify-content: space-between;
    align-items: center;
    flex-wrap: wrap;
}

.user-info h1 {
    color: #4a6fa5;
    margin-bottom: 5px;
}

.logout-link {
    color: #ff4757;
    text-decoration: none;
}

.logout-link:hover {
    text-decoration: underline;
}

.stats {
    display: flex;
    gap: 20px;
}

.stat {
    text-align: center;
    padding: 10px 20px;
    background: #f8f9fa;
    border-radius: 5px;
}

.stat i {
    font-size: 1.5em;
    color: #4a6fa5;
    display: block;
    margin-bottom: 5px;
}

.dashboard-content {
    display: grid;
    grid-template-columns: repeat(auto-fit, minmax(350px, 1fr));
    gap: 20px;
}

.section {
    background: white;
    padding: 20px;
    border-radius: 10px;
    box-shadow: 0 3px 10px rgba(0,0,0,0.1);
}

.section-header {
    display: flex;
    justify-content: space-between;
    align-items: center;
    margin-bottom: 20px;
    padding-bottom: 10px;
    border-bottom: 2px solid #f1f1f1;
}

.section-header h2 {
    color: #4a6fa5;
}

.note-item, .todo-item {
    background: #f8f9fa;
    padding: 15px;
    margin-bottom: 10px;
    border-radius: 5px;
    border-left: 4px solid #4a6fa5;
}

.todo-item {
    display: flex;
    align-items: center;
    gap: 10px;
}

.note-content {
    margin-bottom: 10px;
}

.note-meta {
    display: flex;
    justify-content: space-between;
    align-items: center;
    color: #666;
    font-size: 0.9em;
}

.todo-content {
    flex-grow: 1;
}

.todo-content.done {
    text-decoration: line-through;
    color: #999;
}

.checkbox-container {
    display: block;
    position: relative;
    cursor: pointer;
    user-select: none;
}

.checkbox-container input {
    position: absolute;
    opacity: 0;
    cursor: pointer;
}

.checkmark {
    position: relative;
    height: 20px;
    width: 20px;
    background-color: #eee;
    border-radius: 3px;
}

.checkbox-container:hover input ~ .checkmark {
    background-color: #ccc;
}

.checkbox-container input:checked ~ .checkmark {
    background-color: #4a6fa5;
}

.checkmark:after {
    content: "";
    position: absolute;
    display: none;
}

.checkbox-container input:checked ~ .checkmark:after {
    display: block;
}

.checkbox-container .checkmark:after {
    left: 7px;
    top: 3px;
    width: 5px;
    height: 10px;
    border: solid white;
    border-width: 0 2px 2px 0;
    transform: rotate(45deg);
}

.empty-state {
    text-align: center;
    padding: 40px 20px;
    color: #999;
}

.empty-state i {
    font-size: 3em;
    margin-bottom: 15px;
    color: #ddd;
}

.info-box {
    padding: 20px;
    background: #f8f9fa;
    border-radius: 5px;
}

.info-box p {
    margin-bottom: 10px;
    padding: 5px 0;
    border-bottom: 1px solid #eee;
}

.info-box i {
    color: #4a6fa5;
    margin-right: 10px;
}

footer {
    text-align: center;
    padding: 20px;
    color: #666;
    margin-top: 40px;
}

@media (max-width: 768px) {
    .dashboard-header {
        flex-direction: column;
        text-align: center;
        gap: 20px;
    }
    
    .stats {
        justify-content: center;
    }
    
    .features {
        flex-direction: column;
    }
    
    .hero h1 {
        font-size: 2em;
    }
    
    .auth-buttons .btn {
        display: block;
        margin: 10px 0;
    }
}
EOF
    
    print_success "CSS файл создан"
}

# Создание JavaScript файла
create_js_file() {
    cat > /var/www/simple-auth/js/script.js << 'EOF'
document.addEventListener('DOMContentLoaded', function() {
    const passwordInput = document.getElementById('password');
    const confirmPasswordInput = document.getElementById('confirm_password');
    
    if (passwordInput && confirmPasswordInput) {
        passwordInput.addEventListener('input', checkPasswordStrength);
        confirmPasswordInput.addEventListener('input', checkPasswordMatch);
    }
});

function checkPasswordStrength() {
    const password = document.getElementById('password').value;
    const strengthDiv = document.getElementById('password-strength');
    
    if (!strengthDiv) return;
    
    let strength = 0;
    let message = '';
    let color = '';
    
    if (password.length >= 8) strength++;
    if (/[A-Z]/.test(password)) strength++;
    if (/[0-9]/.test(password)) strength++;
    if (/[^A-Za-z0-9]/.test(password)) strength++;
    
    switch(strength) {
        case 0:
        case 1:
            message = 'Слабый пароль';
            color = '#ff4757';
            break;
        case 2:
            message = 'Средний пароль';
            color = '#ffa502';
            break;
        case 3:
            message = 'Хороший пароль';
            color = '#2ed573';
            break;
        case 4:
            message = 'Отличный пароль';
            color = '#1e90ff';
            break;
    }
    
    strengthDiv.innerHTML = `<span style="color:${color}">${message}</span>`;
}

function checkPasswordMatch() {
    const password = document.getElementById('password').value;
    const confirm = document.getElementById('confirm_password').value;
    const matchDiv = document.getElementById('password-match');
    
    if (!matchDiv) return;
    
    if (confirm === '') {
        matchDiv.innerHTML = '';
    } else if (password === confirm) {
        matchDiv.innerHTML = '<span style="color:#2ed573">✓ Пароли совпадают</span>';
    } else {
        matchDiv.innerHTML = '<span style="color:#ff4757">✗ Пароли не совпадают</span>';
    }
}

async function saveNote() {
    const content = document.getElementById('newNote').value.trim();
    
    if (!content) {
        alert('Введите текст заметки');
        return;
    }
    
    try {
        const response = await fetch('api/save_data.php', {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json'
            },
            body: JSON.stringify({
                type: 'note',
                content: content
            })
        });
        
        const result = await response.json();
        
        if (result.success) {
            const notesList = document.getElementById('notesList');
            const emptyState = notesList.querySelector('.empty-state');
            if (emptyState) {
                emptyState.remove();
            }
            
            const noteItem = document.createElement('div');
            noteItem.className = 'note-item';
            noteItem.setAttribute('data-id', result.id);
            noteItem.innerHTML = `
                <div class="note-content">${content.replace(/\n/g, '<br>')}</div>
                <div class="note-meta">
                    <small>${result.created_at}</small>
                    <button class="btn-icon" onclick="deleteNote(${result.id})">
                        <i class="fas fa-trash"></i>
                    </button>
                </div>
            `;
            
            notesList.insertBefore(noteItem, notesList.firstChild);
            
            document.getElementById('newNote').value = '';
            hideNoteForm();
            updateStats();
        } else {
            alert('Ошибка сохранения: ' + result.message);
        }
    } catch (error) {
        alert('Ошибка сети: ' + error.message);
    }
}

async function saveTodo() {
    const content = document.getElementById('newTodo').value.trim();
    
    if (!content) {
        alert('Введите текст задачи');
        return;
    }
    
    try {
        const response = await fetch('api/save_data.php', {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json'
            },
            body: JSON.stringify({
                type: 'todo',
                content: content
            })
        });
        
        const result = await response.json();
        
        if (result.success) {
            const todosList = document.getElementById('todosList');
            const emptyState = todosList.querySelector('.empty-state');
            if (emptyState) {
                emptyState.remove();
            }
            
            const todoItem = document.createElement('div');
            todoItem.className = 'todo-item';
            todoItem.setAttribute('data-id', result.id);
            todoItem.innerHTML = `
                <label class="checkbox-container">
                    <input type="checkbox" onchange="toggleTodo(${result.id}, this)">
                    <span class="checkmark"></span>
                </label>
                <div class="todo-content">${content}</div>
                <button class="btn-icon" onclick="deleteTodo(${result.id})">
                    <i class="fas fa-trash"></i>
                </button>
            `;
            
            todosList.insertBefore(todoItem, todosList.firstChild);
            
            document.getElementById('newTodo').value = '';
            hideTodoForm();
            updateStats();
        } else {
            alert('Ошибка сохранения: ' + result.message);
        }
    } catch (error) {
        alert('Ошибка сети: ' + error.message);
    }
}

async function deleteNote(noteId) {
    if (!confirm('Удалить эту заметку?')) return;
    
    try {
        const response = await fetch(`api/delete_data.php?id=${noteId}&type=note`, {
            method: 'DELETE'
        });
        
        const result = await response.json();
        
        if (result.success) {
            const noteElement = document.querySelector(`.note-item[data-id="${noteId}"]`);
            if (noteElement) {
                noteElement.remove();
                
                const notesList = document.getElementById('notesList');
                if (notesList.children.length === 0) {
                    notesList.innerHTML = `
                        <div class="empty-state">
                            <i class="fas fa-sticky-note"></i>
                            <p>У вас пока нет заметок</p>
                        </div>
                    `;
                }
                
                updateStats();
            }
        } else {
            alert('Ошибка удаления: ' + result.message);
        }
    } catch (error) {
        alert('Ошибка сети: ' + error.message);
    }
}

async function deleteTodo(todoId) {
    if (!confirm('Удалить эту задачу?')) return;
    
    try {
        const response = await fetch(`api/delete_data.php?id=${todoId}&type=todo`, {
            method: 'DELETE'
        });
        
        const result = await response.json();
        
        if (result.success) {
            const todoElement = document.querySelector(`.todo-item[data-id="${todoId}"]`);
            if (todoElement) {
                todoElement.remove();
                
                const todosList = document.getElementById('todosList');
                if (todosList.children.length === 0) {
                    todosList.innerHTML = `
                        <div class="empty-state">
                            <i class="fas fa-tasks"></i>
                            <p>У вас пока нет задач</p>
                        </div>
                    `;
                }
                
                updateStats();
            }
        } else {
            alert('Ошибка удаления: ' + result.message);
        }
    } catch (error) {
        alert('Ошибка сети: ' + error.message);
    }
}

async function toggleTodo(todoId, checkbox) {
    const todoContent = checkbox.parentNode.nextElementSibling;
    const isDone = checkbox.checked;
    
    try {
        const response = await fetch('api/save_data.php', {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json'
            },
            body: JSON.stringify({
                type: 'todo',
                content: (isDone ? '[DONE] ' : '') + todoContent.textContent.replace('[DONE] ', '')
            })
        });
        
        const result = await response.json();
        
        if (result.success) {
            if (isDone) {
                todoContent.classList.add('done');
            } else {
                todoContent.classList.remove('done');
            }
        } else {
            checkbox.checked = !isDone;
            alert('Ошибка обновления задачи');
        }
    } catch (error) {
        checkbox.checked = !isDone;
        alert('Ошибка сети: ' + error.message);
    }
}

function updateStats() {
    const notesCount = document.querySelectorAll('.note-item').length;
    const todosCount = document.querySelectorAll('.todo-item').length;
    
    const statsElements = document.querySelectorAll('.stat span');
    if (statsElements.length >= 2) {
        statsElements[0].textContent = notesCount + ' заметок';
        statsElements[1].textContent = todosCount + ' задач';
    }
}
EOF
    
    print_success "JavaScript файл создан"
}

# Создание .htaccess файла
create_htaccess_file() {
    cat > /var/www/simple-auth/.htaccess << 'EOF'
AddType application/x-httpd-php .php

<FilesMatch "\.(db|sqlite|ini|log)$">
    Order allow,deny
    Deny from all
</FilesMatch>

Options -Indexes

ErrorDocument 404 /index.php

<IfModule mod_headers.c>
    Header set Access-Control-Allow-Origin "*"
    Header set Access-Control-Allow-Methods "GET, POST, PUT, DELETE, OPTIONS"
    Header set Access-Control-Allow-Headers "Content-Type, Authorization"
</IfModule>

RewriteEngine On
RewriteCond %{REQUEST_FILENAME} !-f
RewriteCond %{REQUEST_FILENAME} !-d
RewriteRule ^(.*)$ index.php [QSA,L]
EOF
    
    print_success ".htaccess файл создан"
}

# Настройка Apache для Ubuntu/Debian
configure_apache_debian() {
    local site_conf="/etc/apache2/sites-available/simple-auth.conf"
    
    cat > "$site_conf" << EOF
<VirtualHost *:80>
    ServerName localhost
    DocumentRoot /var/www/simple-auth
    
    <Directory /var/www/simple-auth>
        Options Indexes FollowSymLinks
        AllowOverride All
        Require all granted
        
        # Настройки безопасности
        <FilesMatch "\.(db|sqlite|ini|log)$">
            Require all denied
        </FilesMatch>
    </Directory>
    
    ErrorLog \${APACHE_LOG_DIR}/simple-auth-error.log
    CustomLog \${APACHE_LOG_DIR}/simple-auth-access.log combined
</VirtualHost>

<VirtualHost *:443>
    ServerName localhost
    DocumentRoot /var/www/simple-auth
    
    <Directory /var/www/simple-auth>
        Options Indexes FollowSymLinks
        AllowOverride All
        Require all granted
        
        <FilesMatch "\.(db|sqlite|ini|log)$">
            Require all denied
        </FilesMatch>
    </Directory>
    
    ErrorLog \${APACHE_LOG_DIR}/simple-auth-ssl-error.log
    CustomLog \${APACHE_LOG_DIR}/simple-auth-ssl-access.log combined
    
    # Для HTTPS (раскомментировать после настройки SSL)
    # SSLEngine on
    # SSLCertificateFile /path/to/cert.pem
    # SSLCertificateKeyFile /path/to/privkey.pem
</VirtualHost>
EOF
    
    # Отключаем стандартный сайт и включаем наш
    a2dissite 000-default.conf
    a2ensite simple-auth.conf
    
    # Настройка прав
    chown -R www-data:www-data /var/www/simple-auth
    chmod -R 755 /var/www/simple-auth
    chmod 777 /var/www/simple-auth/database
    
    # Перезапуск Apache
    systemctl restart apache2
    
    print_success "Apache настроен для Debian/Ubuntu"
}

# Настройка Apache для CentOS/RHEL/Fedora
configure_apache_centos() {
    local site_conf="/etc/httpd/conf.d/simple-auth.conf"
    
    cat > "$site_conf" << EOF
<VirtualHost *:80>
    ServerName localhost
    DocumentRoot /var/www/simple-auth
    
    <Directory /var/www/simple-auth>
        Options Indexes FollowSymLinks
        AllowOverride All
        Require all granted
        
        <FilesMatch "\.(db|sqlite|ini|log)$">
            Require all denied
        </FilesMatch>
    </Directory>
    
    ErrorLog /var/log/httpd/simple-auth-error.log
    CustomLog /var/log/httpd/simple-auth-access.log combined
</VirtualHost>
EOF
    
    # Настройка SELinux
    if command -v setsebool >/dev/null 2>&1; then
        setsebool -P httpd_unified 1
        chcon -R -t httpd_sys_rw_content_t /var/www/simple-auth/database
    fi
    
    # Настройка прав
    chown -R apache:apache /var/www/simple-auth
    chmod -R 755 /var/www/simple-auth
    chmod 777 /var/www/simple-auth/database
    
    # Настройка firewalld
    if command -v firewall-cmd >/dev/null 2>&1; then
        firewall-cmd --permanent --add-service=http
        firewall-cmd --permanent --add-service=https
        firewall-cmd --reload
    fi
    
    # Перезапуск Apache
    systemctl restart httpd
    systemctl enable httpd
    
    print_success "Apache настроен для CentOS/RHEL/Fedora"
}

# Настройка Apache для Arch Linux
configure_apache_arch() {
    local site_conf="/etc/httpd/conf/extra/simple-auth.conf"
    
    cat > "$site_conf" << EOF
<VirtualHost *:80>
    ServerName localhost
    DocumentRoot /var/www/simple-auth
    
    <Directory /var/www/simple-auth>
        Options Indexes FollowSymLinks
        AllowOverride All
        Require all granted
        
        <FilesMatch "\.(db|sqlite|ini|log)$">
            Require all denied
        </FilesMatch>
    </Directory>
    
    ErrorLog /var/log/httpd/simple-auth-error.log
    CustomLog /var/log/httpd/simple-auth-access.log combined
</VirtualHost>
EOF
    
    # Добавляем Include в основной конфиг
    echo "Include conf/extra/simple-auth.conf" >> /etc/httpd/conf/httpd.conf
    
    # Настройка прав
    chown -R http:http /var/www/simple-auth
    chmod -R 755 /var/www/simple-auth
    chmod 777 /var/www/simple-auth/database
    
    # Перезапуск Apache
    systemctl restart httpd
    systemctl enable httpd
    
    print_success "Apache настроен для Arch Linux"
}

# Настройка веб-сервера
configure_webserver() {
    print_info "Настройка веб-сервера..."
    
    case $OS in
        *Ubuntu*|*Debian*)
            configure_apache_debian
            ;;
        *CentOS*|*Red*Hat*|*Fedora*)
            configure_apache_centos
            ;;
        *Arch*)
            configure_apache_arch
            ;;
        *)
            print_warning "Автоматическая настройка для $OS не поддерживается"
            print_info "Настройте веб-сервер вручную:"
            print_info "- Документ рут: /var/www/simple-auth"
            print_info "- Включите mod_rewrite"
            print_info "- Разрешите .htaccess"
            ;;
    esac
}

# Создание тестового пользователя
create_test_user() {
    print_info "Создание тестового пользователя..."
    
    local db_file="/var/www/simple-auth/database/app.db"
    
    # Ждем создания базы данных
    sleep 2
    
    if [ -f "$db_file" ]; then
        # Хэш пароля "admin123"
        local hashed_password='$2y$10$92IXUNpkjO0rOQ5byMi.Ye4oKoEa3Ro9llC/.og/at2.uheWG/igi'
        
        sqlite3 "$db_file" <<EOF
INSERT OR IGNORE INTO users (username, password, email) 
VALUES ('admin', '$hashed_password', 'admin@example.com');
EOF
        
        if [ $? -eq 0 ]; then
            print_success "Тестовый пользователь создан:"
            print_info "Логин: admin"
            print_info "Пароль: admin123"
        else
            print_warning "Не удалось создать тестового пользователя"
        fi
    else
        print_warning "База данных не найдена, тестовый пользователь не создан"
    fi
}

# Проверка установки
verify_installation() {
    print_info "Проверка установки..."
    
    # Проверяем доступность сайта
    local url="http://localhost"
    
    if command -v curl >/dev/null 2>&1; then
        print_info "Проверка доступности сайта..."
        if curl -s -o /dev/null -w "%{http_code}" "$url" | grep -q "200\|302"; then
            print_success "Сайт доступен по адресу: $url"
        else
            print_warning "Сайт может быть недоступен. Проверьте вручную."
        fi
    fi
    
    # Проверяем PHP
    print_info "Проверка PHP..."
    php -v >/dev/null 2>&1 && print_success "PHP установлен" || print_error "PHP не установлен"
    
    # Проверяем Apache
    print_info "Проверка веб-сервера..."
    if systemctl is-active --quiet apache2 2>/dev/null || systemctl is-active --quiet httpd 2>/dev/null; then
        print_success "Веб-сервер запущен"
    else
        print_error "Веб-сервер не запущен"
    fi
    
    # Проверяем базу данных
    print_info "Проверка базы данных..."
    if [ -f "/var/www/simple-auth/database/app.db" ]; then
        print_success "База данных создана"
    else
        print_error "База данных не создана"
    fi
}

# Основная функция
main() {
    clear
    echo "========================================="
    echo "  Установка простого PHP приложения"
    echo "  с авторизацией и SQLite"
    echo "========================================="
    echo
    
    # Проверка root
    check_root
    
    # Определение дистрибутива
    detect_distro
    
    # Установка зависимостей
    install_dependencies
    
    # Создание структуры проекта
    create_project_structure
    
    # Создание файлов
    print_info "Создание файлов приложения..."
    
    create_database_config
    create_auth_file
    create_functions_file
    create_index_file
    create_register_file
    create_login_file
    create_dashboard_file
    create_logout_file
    create_api_files
    create_css_file
    create_js_file
    create_htaccess_file
    
    # Настройка веб-сервера
    configure_webserver
    
    # Создание тестового пользователя
    create_test_user
    
    # Проверка установки
    verify_installation
    
    # Вывод информации
    echo
    echo "========================================="
    echo "          УСТАНОВКА ЗАВЕРШЕНА"
    echo "========================================="
    echo
    print_success "Приложение установлено в /var/www/simple-auth"
    echo
    echo "Доступные страницы:"
    echo "  • Главная: http://localhost/"
    echo "  • Регистрация: http://localhost/register.php"
    echo "  • Вход: http://localhost/login.php"
    echo
    echo "Тестовые данные:"
    echo "  • Логин: admin"
    echo "  • Пароль: admin123"
    echo
    echo "Для начала работы откройте браузер и перейдите по адресу:"
    print_info "http://localhost"
    echo
    echo "Проверьте настройки:"
    echo "  1. Убедитесь, что Apache запущен"
    echo "  2. Проверьте права на папку database"
    echo "  3. При необходимости настройте firewall"
    echo
    print_warning "Для продакшена:"
    echo "  • Настройте SSL/TLS сертификат"
    echo "  • Измените пароли по умолчанию"
    echo "  • Настройте регулярное резервное копирование"
    echo "  • Ограничьте доступ к панели администратора"
    echo
    echo "========================================="
}

# Запуск основной функции
main "$@"
